import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../components/announcements/announce_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/csv_export.dart' show fetchAllPages;
import '../../lib/date_utils.dart' show getEndOfMonthIST, getISTDateParts, monthNames;
import '../../lib/isolates.dart';
import '../../models/attendance.dart' show formatLateMinutes;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/admin_data.dart';
import 'components/family_notify.dart';

/// One student's month.
class StudentAttendanceStat {
  final String id;
  final int total, attended, late, lateMinutes;
  const StudentAttendanceStat({required this.id, required this.total, required this.attended, required this.late, required this.lateMinutes});
  double get percent => total == 0 ? 0 : attended / total * 100;
}

/// One tutor's attendance saves: with a scanned class QR vs without.
class TutorVerification {
  final String id;
  final int qrSaves, manualSaves, scans;
  const TutorVerification({required this.id, required this.qrSaves, required this.manualSaves, required this.scans});
  int get saves => qrSaves + manualSaves;
}

class AttendanceAggregate {
  final List<StudentAttendanceStat> students;
  final List<TutorVerification> tutors;
  final int rows;
  const AttendanceAggregate({required this.students, required this.tutors, required this.rows});
}

/// Pure fold of attendance + check-in rows (runs in an isolate for big months). Attended = present + late.
AttendanceAggregate aggregateAttendance(List<Map<String, dynamic>> attendance, List<Map<String, dynamic>> checkins) {
  final acc = <String, List<int>>{}; // id → [total, attended, late, lateMinutes]
  for (final a in attendance) {
    final id = a['student_id'];
    if (id is! String) continue;
    final s = acc[id] ??= [0, 0, 0, 0];
    s[0]++;
    switch (a['status']) {
      case 'present':
        s[1]++;
      case 'late':
        s[1]++;
        s[2]++;
        s[3] += (a['late_minutes'] as num?)?.toInt() ?? 0;
    }
  }
  final tut = <String, List<int>>{}; // id → [qr saves, manual saves, scans]
  for (final c in checkins) {
    final id = c['tutor_id'];
    if (id is! String) continue;
    final t = tut[id] ??= [0, 0, 0];
    switch (c['source']) {
      case 'save':
        t[0]++;
      case 'manual':
        t[1]++;
      case 'scan':
        t[2]++;
    }
  }
  return AttendanceAggregate(
    students: [
      for (final e in acc.entries) StudentAttendanceStat(id: e.key, total: e.value[0], attended: e.value[1], late: e.value[2], lateMinutes: e.value[3]),
    ],
    tutors: [for (final e in tut.entries) TutorVerification(id: e.key, qrSaves: e.value[0], manualSaves: e.value[1], scans: e.value[2])]
      ..sort((a, b) => b.saves.compareTo(a.saves)),
    rows: attendance.length,
  );
}

/// Below [threshold]% with at least one marked class, lowest first.
List<StudentAttendanceStat> defaulters(List<StudentAttendanceStat> all, double threshold) =>
    all.where((s) => s.total > 0 && s.percent < threshold).toList()..sort((a, b) => a.percent.compareTo(b.percent));

/// Late [minLate]+ times, most late (then most minutes) first.
List<StudentAttendanceStat> latecomers(List<StudentAttendanceStat> all, {int minLate = 3}) =>
    all.where((s) => s.late >= minLate).toList()..sort((a, b) => b.late != a.late ? b.late.compareTo(a.late) : b.lateMinutes.compareTo(a.lateMinutes));

class _Insights {
  final AttendanceAggregate agg;
  final Map<String, String> names;
  final bool checkinsAvailable;
  const _Insights(this.agg, this.names, this.checkinsAvailable);
}

typedef _Month = ({int month, int year});

Future<_Insights> _load(_Month m, String? batchId) async {
  final start = '${m.year}-${m.month.toString().padLeft(2, '0')}-01';
  final end = getEndOfMonthIST(DateTime.utc(m.year, m.month, 15));
  final r = await Future.wait<Object?>([
    // PostgREST answers at most 1000 rows per request: page through the month (bounded to 30k marks).
    withOptionalColumn(
      'late_minutes',
      (x) => fetchAllPages(cap: 30000, (from, to) {
        var q = supabase.from('attendance').select('student_id, status$x').gte('date', start).lte('date', end);
        if (batchId != null) q = q.eq('batch_id', batchId);
        return q.order('id').range(from, to);
      }),
    ),
    optional(() {
      var q = supabase.from('attendance_checkins').select('tutor_id, source').gte('checkin_date', start).lte('checkin_date', end);
      if (batchId != null) q = q.eq('batch_id', batchId);
      return q.limit(5000);
    }()),
  ]);
  final attendance = r[0] as List<Map<String, dynamic>>;
  final checkins = r[1] as List<Map<String, dynamic>>?;
  final agg = await runHeavy(() => aggregateAttendance(attendance, checkins ?? const []), size: attendance.length * 48);
  final ids = [...agg.students.map((s) => s.id), ...agg.tutors.map((t) => t.id)];
  final names = <String, String>{};
  final chunks = await Future.wait([
    for (var i = 0; i < ids.length; i += 200)
      supabase.from('profiles').select('id, full_name, email').inFilter('id', ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200)),
  ]);
  for (final rows in chunks) {
    for (final p in rows) {
      final n = (p['full_name'] as String?)?.trim() ?? '';
      names[p['id'] as String] = n.isNotEmpty ? n : (p['email'] ?? 'Unknown').toString();
    }
  }
  return _Insights(agg, names, checkins != null);
}

/// Admin attendance insights for a month (optionally one batch): defaulters under a threshold, chronic
/// latecomers, and QR-verified vs manual attendance saves per tutor. Route: /admin/attendance-insights.
class AdminAttendanceInsightsScreen extends HookConsumerWidget {
  const AdminAttendanceInsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final months = useMemoized(() {
      final now = getISTDateParts(DateTime.now());
      return [for (var i = 0; i < 6; i++) (month: (now.month - i - 1) % 12 + 1, year: now.year - ((i - now.month + 12) ~/ 12))];
    });
    final month = useState<_Month>(months.first);
    final batchId = useState<String?>(null);
    final threshold = useState(75.0);

    final batches = useAsyncData<List<Map<String, dynamic>>>(
      () => supabase.from('batches').select('id, name').eq('is_active', true).order('name'),
      cacheKey: 'admin-insights-batches',
      decode: (j) => [for (final e in j as List) Map<String, dynamic>.from(e as Map)],
    );
    final q = useAsyncData<_Insights>(() => _load(month.value, batchId.value), keys: [month.value, batchId.value]);
    final d = q.data;

    final low = useMemoized(() => d == null ? const <StudentAttendanceStat>[] : defaulters(d.agg.students, threshold.value), [d, threshold.value]);
    final lates = useMemoized(() => d == null ? const <StudentAttendanceStat>[] : latecomers(d.agg.students), [d]);
    final lowRows = useWindowed(low, pageSize: 15);
    final lateRows = useWindowed(lates, pageSize: 15);

    String name(String id) => d?.names[id] ?? 'Unknown';
    String? known(String id) => d?.names[id];
    final monthName = monthNames[month.value.month - 1];

    /// Composer for one family ([one]) or for every family on a list, prefilled and still editable.
    Future<void> notify(List<StudentAttendanceStat> list, FamilyAlert alert, {StudentAttendanceStat? one}) => showAnnounceSheet(
      context,
      recipients: familyRecipients(one != null ? [one.id] : list.map((s) => s.id)),
      audienceLabel: one != null ? familiesLabel(1, name: known(one.id)) : familiesLabel(familyRecipients(list.map((s) => s.id)).length),
      title: alert.title,
      message: alert.message,
      type: alert.type,
      link: alert.link,
    );

    Widget studentRow(StudentAttendanceStat s, String trailing, Color tint, FamilyAlert alert) => InsightStudentRow(
      key: ValueKey(s.id),
      name: name(s.id),
      stat: s,
      trailing: trailing,
      tint: tint,
      onOpen: () => context.push('/admin/students/${s.id}'),
      onNotify: () => notify(const [], alert, one: s),
    );

    Widget notifyAll(List<StudentAttendanceStat> list, FamilyAlert alert) => Padding(
      padding: const EdgeInsets.only(bottom: Spacing.xs),
      child: AppButton(
        title: 'Notify ${familiesLabel(familyRecipients(list.map((s) => s.id)).length)}',
        size: ButtonSize.sm,
        variant: ButtonVariant.outline,
        onPressed: () => notify(list, alert),
        icon: Icon(LucideIcons.bellRing, size: 15, color: c.foreground),
      ),
    );

    final overall = d == null || d.agg.students.isEmpty
        ? null
        : (d.agg.students.fold<int>(0, (a, s) => a + s.attended) / d.agg.students.fold<int>(0, (a, s) => a + s.total).clamp(1, 1 << 30) * 100).round();
    final qr = d?.agg.tutors.fold<int>(0, (a, t) => a + t.qrSaves) ?? 0;
    final manual = d?.agg.tutors.fold<int>(0, (a, t) => a + t.manualSaves) ?? 0;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Attendance insights'),
      body: AppScreen(
        onRefresh: q.refresh,
        refreshing: q.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: AppSelect<_Month>(
                          label: 'Month',
                          value: month.value,
                          onChanged: (v) => month.value = v,
                          options: [for (final m in months) SelectOption(value: m, label: '${monthNames[m.month - 1]} ${m.year}')],
                        ),
                      ),
                      Expanded(
                        child: AppSelect<String>(
                          label: 'Batch',
                          value: batchId.value ?? '',
                          onChanged: (v) => batchId.value = v.isEmpty ? null : v,
                          searchable: (batches.data?.length ?? 0) > 8,
                          options: [
                            const SelectOption(value: '', label: 'All batches'),
                            for (final b in batches.data ?? const <Map<String, dynamic>>[])
                              SelectOption(value: b['id'] as String, label: (b['name'] ?? 'Batch').toString()),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppButton(
                      title: 'Monthly register',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: () => context.push('/admin/attendance-register${batchId.value == null ? '' : '?batchId=${batchId.value}'}'),
                      icon: Icon(LucideIcons.calendarDays, size: 15, color: c.foreground),
                    ),
                  ),
                  const AppText('Defaulter threshold', variant: TextVariant.label),
                  Segmented<double>(
                    value: threshold.value,
                    onChanged: (v) => threshold.value = v,
                    options: const [
                      SegmentOption(value: 60, label: '60%'),
                      SegmentOption(value: 75, label: '75%'),
                      SegmentOption(value: 85, label: '85%'),
                    ],
                  ),
                ],
              ),
            ),
            if (d == null)
              q.error != null ? ErrorState(error: q.error, onRetry: q.refetch) : const SkeletonList(count: 4, lines: 2)
            else ...[
              StatGrid(
                gap: Spacing.sm,
                children: [
                  StatTile(
                    label: 'Overall attendance',
                    value: overall == null ? '—' : '$overall%',
                    icon: Icon(LucideIcons.calendarCheck, size: 20, color: Palette.blue[600]),
                    color: Palette.blue[600],
                    sub: '${d.agg.rows} marks',
                  ),
                  StatTile(
                    label: 'Below ${threshold.value.round()}%',
                    value: low.length,
                    icon: Icon(LucideIcons.triangleAlert, size: 20, color: Palette.red[600]),
                    color: Palette.red[600],
                    sub: 'Defaulters',
                  ),
                  StatTile(
                    label: 'Chronic latecomers',
                    value: lates.length,
                    icon: Icon(LucideIcons.clock, size: 20, color: Palette.amber[600]),
                    color: Palette.amber[600],
                    sub: 'Late 3+ times',
                  ),
                  StatTile(
                    label: 'QR-verified saves',
                    value: qr + manual == 0 ? '—' : '${(qr / (qr + manual) * 100).round()}%',
                    icon: Icon(LucideIcons.scanQrCode, size: 20, color: Palette.emerald[600]),
                    color: Palette.emerald[600],
                    sub: '$qr QR · $manual manual',
                  ),
                ],
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CardHeader(title: 'Defaulters (${low.length})', subtitle: 'Attendance below ${threshold.value.round()}% this month'),
                    if (low.isEmpty)
                      const AppText('Nobody is below the threshold.', variant: TextVariant.small, tone: TextTone.muted)
                    else
                      notifyAll(low, lowAttendanceAlert(month: monthName, threshold: threshold.value.round())),
                    for (final s in lowRows.visible)
                      studentRow(
                        s,
                        '${s.percent.round()}%',
                        s.percent < 60 ? Palette.red[600]! : Palette.amber[600]!,
                        lowAttendanceAlert(name: known(s.id), month: monthName, percent: s.percent.round(), attended: s.attended, total: s.total),
                      ),
                    ShowMore(remaining: lowRows.remaining, pageSize: lowRows.pageSize, onTap: lowRows.showMore),
                  ],
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CardHeader(title: 'Chronic latecomers (${lates.length})', subtitle: 'Late 3 or more times this month'),
                    if (lates.isEmpty)
                      const AppText('No repeated late arrivals.', variant: TextVariant.small, tone: TextTone.muted)
                    else
                      notifyAll(lates, lateArrivalAlert(month: monthName)),
                    for (final s in lateRows.visible)
                      studentRow(
                        s,
                        s.lateMinutes > 0 ? formatLateMinutes(s.lateMinutes) : '${s.late}×',
                        Palette.amber[700]!,
                        lateArrivalAlert(name: known(s.id), month: monthName, times: s.late),
                      ),
                    ShowMore(remaining: lateRows.remaining, pageSize: lateRows.pageSize, onTap: lateRows.showMore),
                  ],
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(title: 'Verification by tutor', subtitle: 'Attendance saves with a scanned class QR vs without'),
                    if (!d.checkinsAvailable)
                      const AppText('Class QR check-ins are not available yet.', variant: TextVariant.small, tone: TextTone.muted)
                    else if (d.agg.tutors.isEmpty)
                      const AppText('No attendance saves logged this month.', variant: TextVariant.small, tone: TextTone.muted)
                    else
                      for (final t in d.agg.tutors)
                        Padding(
                          key: ValueKey(t.id),
                          padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                          child: VerificationBar(label: name(t.id), qr: t.qrSaves, manual: t.manualSaves),
                        ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Name · 12 QR · 3 manual" over a two-tone bar (QR share in green).
class VerificationBar extends ConsumerWidget {
  final String label;
  final int qr, manual;
  const VerificationBar({super.key, required this.label, required this.qr, required this.manual});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final total = qr + manual;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        // Wraps the counts under the name on narrow phones / large text instead of squeezing either.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: Spacing.sm,
          children: [
            AppText(label, variant: TextVariant.label, maxLines: 1),
            AppText('$qr QR · $manual manual', variant: TextVariant.small, tone: TextTone.muted),
          ],
        ),
        RepaintBoundary(
          child: Container(
            height: 8,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: total == 0 ? c.muted : Palette.amber[400], borderRadius: BorderRadius.circular(4)),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: total == 0 ? 0 : qr / total,
                child: Container(color: Palette.emerald[500]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One defaulter / latecomer: the row opens the student's profile, the bell opens the family alert.
class InsightStudentRow extends ConsumerWidget {
  final String name;
  final StudentAttendanceStat stat;
  final String trailing;
  final Color tint;
  final VoidCallback onOpen;
  final VoidCallback onNotify;
  const InsightStudentRow({super.key, required this.name, required this.stat, required this.trailing, required this.tint, required this.onOpen, required this.onNotify});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = stat;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
        child: Row(
          spacing: Spacing.sm,
          children: [
            Avatar(name: name, size: 32),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(name, variant: TextVariant.label, maxLines: 1),
                  AppText('${s.attended}/${s.total} classes${s.late > 0 ? ' · late ${s.late}×' : ''}', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
            AppText(trailing, variant: TextVariant.label, color: tint),
            AppIconButton(
              label: 'Notify the family of $name',
              onPressed: onNotify,
              icon: Icon(LucideIcons.bellRing, size: 18, color: c.primary),
            ),
            Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
          ],
        ),
      ),
    );
  }
}
