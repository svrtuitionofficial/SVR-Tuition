import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestTransformBuilder;

import '../../auth/auth_provider.dart';
import '../../components/students/student_quick_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../lib/churn_risk.dart';
import '../../lib/date_utils.dart' show getDaysAgoIST, getISTDateParts;
import '../../lib/device_tier.dart';
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/my_batches.dart';
import '../../lib/payment_status.dart';
import '../../navigation/router.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'students_attention.dart';

typedef _Row = Map<String, dynamic>;

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
/// An unpaid month only counts against the student after the default due day (matches churn_risk / reminders).
const _feeDueDay = 10;

class _Roster {
  final List<({String id, String name})> batches;
  final List<AttentionStudent> students;
  /// Attendance, marks, fees or the dropout radar could not be read: some signals are missing.
  final bool partial;
  const _Roster({this.batches = const [], this.students = const [], this.partial = false});

  Map<String, dynamic> toJson() => {'batches': [for (final b in batches) {'id': b.id, 'name': b.name}], 'students': [for (final s in students) s.toJson()], 'partial': partial};
  factory _Roster.fromJson(Map<String, dynamic> j) => _Roster(
        batches: [for (final b in ((j['batches'] as List?) ?? const []).whereType<Map>()) (id: (b['id'] ?? '').toString(), name: (b['name'] ?? '').toString())],
        students: [for (final s in ((j['students'] as List?) ?? const []).whereType<Map>()) AttentionStudent.fromJson(Map<String, dynamic>.from(s))],
        partial: j['partial'] == true,
      );
}

/// Every row of a paged query (PostgREST caps a response at 1000).
Future<List<_Row>> _all(PostgrestTransformBuilder<List<_Row>> Function(int from, int to) page, {int cap = 20000}) async {
  final rows = <_Row>[];
  for (var from = 0; from < cap; from += 1000) {
    final data = await page(from, from + 999);
    rows.addAll(data);
    if (data.length < 1000) break;
  }
  return rows;
}

/// `.in()` lists of 200 ids, in parallel.
Future<List<_Row>> _chunked(List<String> ids, Future<List<_Row>> Function(List<String> chunk) query) async =>
    (await Future.wait([for (var i = 0; i < ids.length; i += 200) query(ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200))])).expand((r) => r).toList();

/// Decorating reads: a missing table/column (or RLS denial) hides that signal instead of failing the roster.
Future<T?> _optional<T>(Future<T> f) async {
  try {
    return await f;
  } catch (_) {
    return null;
  }
}

String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

Future<_Roster> _loadRoster(String uid) async {
  final links = await tutorBatchLinkRows(uid);
  final linked = {for (final l in links) (l['batch_id'] ?? '').toString()}..remove('');
  if (linked.isEmpty) return const _Roster();

  final base = await Future.wait<List<_Row>>([
    supabase.from('batches').select('id, name').inFilter('id', linked.toList()).eq('is_active', true).order('name'),
    _all((f, t) => supabase.from('enrollments').select('batch_id, student_id').inFilter('batch_id', linked.toList()).eq('is_active', true).order('student_id').order('batch_id').range(f, t), cap: 5000),
  ]);
  final batches = [for (final b in base[0]) (id: (b['id'] ?? '').toString(), name: (b['name'] ?? '').toString())];
  final active = {for (final b in batches) b.id};
  final enrolled = base[1].where((e) => active.contains(e['batch_id'])).toList();
  final ids = ({for (final e in enrolled) (e['student_id'] ?? '').toString()}..remove('')).toList();
  if (ids.isEmpty) return _Roster(batches: batches);

  final now = getISTDateParts();
  final d30 = getDaysAgoIST(30);
  final results = await Future.wait<Object?>([
    _chunked(ids, (c) => supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone, avatar_url').inFilter('id', c).eq('is_active', true)),
    _optional(_all((f, t) => supabase.from('attendance').select('student_id, date, status').inFilter('batch_id', active.toList()).gte('date', getDaysAgoIST(42)).order('id').range(f, t))),
    _optional(_chunked(ids, (c) => _all((f, t) => supabase.from('marks').select('student_id, score, created_at, exam:exam_id(total_marks)').inFilter('student_id', c).gte('created_at', '${getDaysAgoIST(180)}T00:00:00+05:30').order('created_at', ascending: false).range(f, t), cap: 5000))),
    _optional(_chunked(ids, (c) => supabase.from('payments').select('student_id, status, proof_url, transaction_id').inFilter('student_id', c).eq('month', now.month).eq('year', now.year).limit(1000))),
    // Homework streak, last-test and overdue-fee flags: the shared dropout radar, not a second copy of it.
    // Chunked like the other id lists: one in.(...) of 200+ uuids overflows PostgREST's URL limit. Risk is per student,
    // so concatenating chunk results is exact.
    _optional(Future.wait([for (var i = 0; i < ids.length; i += 200) loadChurnRisk(ids.sublist(i, (i + 200).clamp(0, ids.length)))]).then((r) => r.expand((x) => x).toList())),
  ]);
  final profiles = results[0] as List<_Row>;
  final attendance = results[1] as List<_Row>?;
  final marks = results[2] as List<_Row>?;
  final payments = results[3] as List<_Row>?;
  final churn = results[4] as List<StudentRisk>?;
  final feeDayPassed = now.day > _feeDueDay;

  final students = await runHeavy(
    () => _fold(profiles, enrolled, attendance, marks, payments, churn, d30: d30, feeDayPassed: feeDayPassed),
    size: (attendance?.length ?? 0) * 60 + (marks?.length ?? 0) * 80,
  );
  return _Roster(batches: batches, students: students, partial: attendance == null || marks == null || payments == null || churn == null);
}

List<AttentionStudent> _fold(List<_Row> profiles, List<_Row> enrolled, List<_Row>? attendance, List<_Row>? marks, List<_Row>? payments, List<StudentRisk>? churn, {required String d30, required bool feeDayPassed}) {
  Map<String, List<_Row>> by(List<_Row>? rows) {
    final m = <String, List<_Row>>{};
    for (final r in rows ?? const <_Row>[]) {
      (m[(r['student_id'] ?? '').toString()] ??= []).add(r);
    }
    return m;
  }

  final batchesOf = <String, List<String>>{};
  for (final e in enrolled) {
    final list = batchesOf[(e['student_id'] ?? '').toString()] ??= [];
    final b = (e['batch_id'] ?? '').toString();
    if (!list.contains(b)) list.add(b);
  }
  final attBy = by(attendance), marksBy = by(marks);
  final fees = <String, String>{};
  for (final p in payments ?? const <_Row>[]) {
    final id = (p['student_id'] ?? '').toString();
    if (isPaidLikePaymentStatus(p['status'])) {
      fees[id] = 'paid';
    } else if (fees[id] != 'paid' && isPendingPaymentStatus(p['status']) && (_str(p['proof_url']) != null || _str(p['transaction_id']) != null)) {
      fees[id] = 'awaiting';
    }
  }
  final churnBy = {
    for (final r in churn ?? const <StudentRisk>[]) r.studentId: {for (var i = 0; i < r.flags.length && i < r.reasons.length; i++) r.flags[i]: r.reasons[i]},
  };

  return [
    for (final p in profiles)
      () {
        final id = (p['id'] ?? '').toString();
        final att = (attBy[id] ?? <_Row>[])..sort((a, b) => (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()));
        final recent = att.where((a) => (a['date'] ?? '').toString().compareTo(d30) >= 0).toList();
        final attended = recent.where((a) => a['status'] == 'present' || a['status'] == 'late').length;
        final pct = attendance != null && recent.isNotEmpty ? (attended / recent.length * 100).round() : null;
        final pcts = [
          for (final m in marksBy[id] ?? const <_Row>[])
            () {
              final raw = m['exam'];
              final exam = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
              final total = (exam?['total_marks'] as num?) ?? 0;
              return ((m['score'] as num?) ?? 0) / (total != 0 ? total : 100) * 100;
            }(),
        ];
        final fee = payments == null ? null : (fees[id] ?? 'due');
        final a = assessAttention(
          attendancePct: pct,
          absentStreak: absentStreakOf(att.map((r) => r['status'] as String?)),
          marksDelta: marksTrendOf(pcts),
          feeDue: fee == 'due' && feeDayPassed,
          churn: churnBy[id] ?? const {},
        );
        return AttentionStudent(
          id: id,
          fullName: _str(p['full_name']),
          email: (p['email'] ?? '').toString(),
          phone: _str(p['phone']),
          parentPhone: _str(p['father_phone']) ?? _str(p['mother_phone']),
          avatarUrl: _str(p['avatar_url']),
          batchIds: batchesOf[id] ?? const [],
          attendancePct: pct,
          fee: fee,
          risk: a.score,
          reasons: a.reasons,
        );
      }(),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

// ---------------------------------------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------------------------------------

enum _View { attention, all }

/// Tutor "My Students": everyone across active batches, ranked by who needs attention first.
/// Port + upgrade of web `src/app/tutor/students/PageClient.tsx`.
class TutorStudentsScreen extends HookConsumerWidget {
  const TutorStudentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(userIdProvider) ?? '';

    final q = useAsyncData<_Roster>(
      () => _loadRoster(uid),
      cacheKey: 'tutor-students:v1:$uid',
      keys: [uid],
      enabled: uid.isNotEmpty,
      encode: (r) => r.toJson(),
      decode: (j) => _Roster.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final view = useState(_View.attention);
    final batch = useState<String?>(null);
    final searchCtl = useTextEditingController();
    final search = useDebouncedText(searchCtl);

    final data = q.data;
    final all = data?.students ?? const <AttentionStudent>[];
    final batches = data?.batches ?? const <({String id, String name})>[];
    final attention = useMemoized(() => rankNeedsAttention(all), [data]);
    final batchName = useMemoized(() => {for (final b in batches) b.id: b.name}, [data]);
    // A batch this tutor no longer teaches (stale cache) shows everyone instead of an empty list.
    final batchKey = batch.value != null && batchName.containsKey(batch.value) ? batch.value : null;
    final shown = useMemoized(() => filterAttentionStudents(view.value == _View.attention ? attention : all, query: search, batchId: batchKey), [data, view.value, search, batchKey]);
    final filtering = search.trim().isNotEmpty || batchKey != null;

    void clearFilters() {
      haptics.lightClick();
      searchCtl.clear();
      batch.value = null;
    }

    void openStudent(AttentionStudent s) {
      haptics.lightClick();
      showStudentQuickSheet(
        context,
        student: QuickStudent(id: s.id, fullName: s.fullName, email: s.email),
        onChat: (qs) => context.push(Uri(path: '/tutor/chat/${qs.id}', queryParameters: {'name': s.name, 'email': qs.email}).toString()),
        onRecordFee: (qs) => context.push(Uri(path: '/tutor/fees', queryParameters: {'studentId': qs.id}).toString()),
      );
    }

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Segmented<_View>(
          value: view.value,
          options: const [SegmentOption(value: _View.attention, label: 'Needs attention'), SegmentOption(value: _View.all, label: 'All students')],
          onChanged: (v) {
            if (v == view.value) return;
            haptics.selection();
            view.value = v;
          },
        ),
        AppInput(
          controller: searchCtl,
          minHeight: 48,
          placeholder: 'Search by name or phone',
          textInputAction: TextInputAction.search,
          left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
          right: search.isNotEmpty ? AppIconButton(label: 'Clear search', size: 40, onPressed: searchCtl.clear, icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)) : null,
        ),
        if (batches.length > 1)
          AppSelect<String>(
            value: batchKey ?? '',
            options: [const SelectOption(value: '', label: 'All batches'), for (final b in batches) SelectOption(value: b.id, label: b.name)],
            onChanged: (v) {
              haptics.selection();
              batch.value = v.isEmpty ? null : v;
            },
          ),
        if (data != null && all.isNotEmpty)
          AppText(
            '${view.value == _View.attention ? '${shown.length} need attention' : '${shown.length} of ${all.length} students'}${q.fromCache ? ' · offline copy' : ''}',
            variant: TextVariant.caption,
            tone: TextTone.muted,
            style: _tabular,
          ),
        if (data != null && data.partial)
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
                Icon(LucideIcons.triangleAlert, size: 16, color: Palette.amber[600]),
                Expanded(child: AppText('Some signals (attendance, marks, homework or fees) could not load. Pull to refresh.', variant: TextVariant.small, color: isDark ? Palette.amber[400] : Palette.amber[700])),
              ],
            ),
          ),
      ],
    );

    Widget placeholder() {
      if (q.loading && data == null) return const SkeletonList(count: 6);
      if (q.error != null && data == null) return ErrorState(error: q.error, onRetry: q.refetch);
      if (batches.isEmpty) {
        return EmptyState(
          title: 'No batches assigned yet',
          description: 'Ask an admin to link you to a batch first.',
          icon: Icon(LucideIcons.calendar, size: 26, color: c.mutedForeground),
          action: () => context.pushShared('contact'),
          actionLabel: 'Contact admin',
        );
      }
      if (all.isEmpty) {
        return EmptyState(
          title: 'No students yet',
          description: 'Students appear here once they are enrolled in your batches.',
          icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
          action: () => context.push('/tutor/batches'),
          actionLabel: 'View my batches',
        );
      }
      if (filtering) {
        return EmptyState(
          title: 'No students match',
          description: 'Try another name, phone number or batch.',
          icon: Icon(LucideIcons.searchX, size: 26, color: c.mutedForeground),
          action: clearFilters,
          actionLabel: 'Clear filters',
        );
      }
      return EmptyState(
        title: 'Everyone is on track',
        description: 'No absence streaks, falling marks, missed homework or overdue fees right now.',
        icon: Icon(LucideIcons.circleCheck, size: 26, color: Palette.green[600]),
        action: () {
          haptics.selection();
          view.value = _View.all;
        },
        actionLabel: 'View all students',
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'My Students'),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: RefreshIndicator(
          onRefresh: q.refresh,
          color: c.primary,
          backgroundColor: c.card,
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
            addAutomaticKeepAlives: false,
            itemCount: 1 + (shown.isEmpty ? 1 : shown.length),
            separatorBuilder: (_, i) => SizedBox(height: i == 0 ? Spacing.md : Spacing.sm),
            itemBuilder: (context, i) {
              if (i == 0) return header;
              if (shown.isEmpty) return placeholder();
              final s = shown[i - 1];
              return _StudentRow(
                key: ValueKey(s.id),
                student: s,
                subtitle: s.batchIds.map((b) => batchName[b]).nonNulls.join(', '),
                onTap: () => openStudent(s),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _StudentRow extends ConsumerWidget {
  final AttentionStudent student;
  final String subtitle;
  final VoidCallback onTap;
  const _StudentRow({super.key, required this.student, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = student;
    final pct = s.attendancePct;
    final pctColor = pct == null ? c.mutedForeground : pct >= lowAttendancePercent ? Palette.green[600]! : pct >= 50 ? Palette.amber[600]! : Palette.red[600]!;
    final chips = <Widget>[
      for (var i = 0; i < s.reasons.length; i++) AppBadge(label: s.reasons[i], tone: i == 0 && s.risk >= 3 ? BadgeTone.destructive : BadgeTone.warning),
      if (s.reasons.isEmpty) s.fee == 'awaiting' ? const AppBadge(label: 'Fee awaiting approval', tone: BadgeTone.info) : const AppBadge(label: 'On track', tone: BadgeTone.success),
    ];
    return Semantics(
      label: '${s.name}${s.reasons.isNotEmpty ? ', ${s.reasons.join(', ')}' : ''}. Open summary',
      excludeSemantics: true,
      button: true,
      onTap: onTap,
      child: ListRow(
        title: s.name,
        subtitle: subtitle.isNotEmpty ? subtitle : s.email,
        left: Avatar(name: s.name, email: s.email, url: s.avatarUrl, size: 40),
        badge: Wrap(spacing: 6, runSpacing: 4, children: chips),
        right: pct == null
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  AppText('$pct%', variant: TextVariant.subheading, color: pctColor, style: _tabular),
                  const AppText('30 days', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
        onTap: onTap,
      ),
    );
  }
}
