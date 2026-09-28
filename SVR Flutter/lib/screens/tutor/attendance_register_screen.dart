import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:printing/printing.dart';

import '../../auth/auth_provider.dart';
import '../../components/attendance/register_data.dart';
import '../../components/attendance/register_grid.dart';
import '../../components/attendance/register_pdf.dart';
import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/csv_export.dart' show fetchAllPages;
import '../../lib/date_utils.dart' show formatDisplayDateIST, getISTDateParts, getTodayIST;
import '../../lib/isolates.dart';
import '../../lib/monitoring.dart';
import '../../lib/my_batches.dart';
import '../../lib/share.dart' show shareTextFile;
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../student/attendance/attendance_data.dart' show withLateMinutes;

typedef _Row = Map<String, dynamic>;
typedef _Month = ({int year, int month});

class RegisterBatch {
  final String id, name, subject;
  final bool isActive;
  const RegisterBatch({required this.id, required this.name, required this.subject, this.isActive = true});
  factory RegisterBatch.fromJson(Map<String, dynamic> j) => RegisterBatch(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    subject: (j['subject'] ?? '').toString(),
    isActive: j['is_active'] != false,
  );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subject': subject, 'is_active': isActive};
}

/// Query parameter of the route this screen was opened with; null outside a router (tests) or when absent.
String? routeQueryParam(BuildContext context, String key) {
  try {
    final v = GoRouterState.of(context).uri.queryParameters[key];
    return v == null || v.isEmpty ? null : v;
  } catch (_) {
    return null;
  }
}

Future<List<RegisterBatch>> _loadBatches(String uid, bool isAdmin) async {
  const cols = 'id, name, subject, is_active';
  List<_Row> rows;
  if (isAdmin) {
    rows = await supabase.from('batches').select(cols).eq('is_active', true).order('name').limit(500);
  } else {
    final ids = (await tutorBatchLinkRows(uid)).map((l) => (l['batch_id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
    if (ids.isEmpty) return const [];
    // A past month of a batch that has since closed is still this tutor's register.
    rows = await supabase.from('batches').select(cols).inFilter('id', ids).order('name');
  }
  final list = rows.map(RegisterBatch.fromJson).toList();
  return [...list.where((b) => b.isActive), ...list.where((b) => !b.isActive)];
}

/// Approved leave ranges touching the month. Never throws: no table yet (or no access) reads as nobody on leave.
Future<List<_Row>> _approvedLeaves(List<String> ids, String start, String end) async {
  try {
    final chunks = await Future.wait([
      for (var i = 0; i < ids.length; i += 200)
        supabase
            .from('leave_requests')
            .select('student_id, start_date, end_date')
            .inFilter('student_id', ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200))
            .eq('status', 'approved')
            .lte('start_date', end)
            .gte('end_date', start)
            .limit(1000),
    ]);
    return [for (final c in chunks) ...c];
  } catch (_) {
    return const [];
  }
}

// Own scope on purpose: the closure sent to the isolate must capture plain data only.
Future<AttendanceRegister> _fold(int year, int month, List<RegisterStudent> students, List<_Row> attendance, List<_Row> leaves, String today) => runHeavy(
  () => buildRegister(year: year, month: month, students: students, attendance: attendance, leaves: leaves, todayIso: today),
  size: attendance.length * 64 + 1,
);

Future<String> _csv(AttendanceRegister r) => runHeavy(() => registerCsv(r), size: r.marks.length * 12);

/// One batch's month: roster (active students plus anyone marked that month), marks, approved leave.
Future<AttendanceRegister> loadRegister(String batchId, int year, int month) async {
  final mm = month.toString().padLeft(2, '0');
  final start = '$year-$mm-01', end = '$year-$mm-${daysInMonth(year, month).toString().padLeft(2, '0')}';
  final (enrolled, attendance) = await (
    supabase.from('enrollments').select('student_id').eq('batch_id', batchId).eq('is_active', true).limit(1000),
    // 60 students × 31 days is past PostgREST's 1000-row page: read the month page by page.
    withLateMinutes(
      (late) => fetchAllPages(
        cap: 20000,
        (from, to) => supabase
            .from('attendance')
            .select('student_id, date, status, notes$late')
            .eq('batch_id', batchId)
            .gte('date', start)
            .lte('date', end)
            .order('date')
            .order('id')
            .range(from, to),
      ),
    ),
  ).wait;
  final active = {for (final e in enrolled) (e['student_id'] ?? '').toString()}..remove('');
  final ids = {...active, for (final a in attendance) (a['student_id'] ?? '').toString()}.where((id) => id.isNotEmpty).toList();
  if (ids.isEmpty) return buildRegister(year: year, month: month, students: const [], attendance: const []);
  final (profiles, leaves) = await (
    Future.wait([
      for (var i = 0; i < ids.length; i += 200)
        supabase.from('profiles').select('id, full_name, email').inFilter('id', ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200)),
    ]),
    _approvedLeaves(ids, start, end),
  ).wait;
  final names = <String, String>{};
  for (final p in profiles.expand((c) => c)) {
    final n = ((p['full_name'] as String?) ?? '').trim();
    names[(p['id'] ?? '').toString()] = n.isNotEmpty ? n : (p['email'] ?? 'Student').toString();
  }
  final students = [for (final id in ids) RegisterStudent(id: id, name: names[id] ?? 'Student', active: active.contains(id))]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return _fold(year, month, students, attendance, leaves, getTodayIST());
}

/// Monthly attendance register: students × days of one batch, with totals and CSV / PDF export.
/// Routes: '/tutor/attendance-register' and '/admin/attendance-register' ([admin]: every active batch).
class AttendanceRegisterScreen extends HookConsumerWidget {
  final bool? admin;
  final String? batchId;
  const AttendanceRegisterScreen({super.key, this.admin, this.batchId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final isAdmin = admin ?? ref.watch(roleProvider) == UserRole.admin;
    final today = useMemoized(getTodayIST, const []);
    final now = useMemoized(() {
      final p = getISTDateParts(DateTime.now());
      return (year: p.year, month: p.month);
    }, const []);
    final month = useState<_Month>(now);
    final wanted = batchId ?? routeQueryParam(context, 'batchId');
    final selected = useState(wanted ?? '');
    final exporting = useState(false);
    useEffect(() {
      if (wanted != null) selected.value = wanted;
      return null;
    }, [wanted]);

    final batches = useAsyncData<List<RegisterBatch>>(
      () => _loadBatches(uid, isAdmin),
      cacheKey: 'att-register-batches:$uid:${isAdmin ? 'admin' : 'tutor'}',
      keys: [uid, isAdmin],
      encode: (l) => l.map((b) => b.toJson()).toList(),
      decode: (j) => (j as List).whereType<Map>().map((m) => RegisterBatch.fromJson(Map<String, dynamic>.from(m))).toList(),
    );
    final list = batches.data ?? const <RegisterBatch>[];
    // A batch that is not (or no longer) in the list falls back to the first one.
    final batch = list.where((b) => b.id == selected.value).firstOrNull ?? list.firstOrNull;
    final batchKey = batch?.id ?? '';

    final reg = useAsyncData<AttendanceRegister>(
      () => loadRegister(batchKey, month.value.year, month.value.month),
      cacheKey: 'att-register:v1:$uid:$batchKey:${month.value.year}-${month.value.month}',
      keys: [batchKey, month.value.year, month.value.month],
      enabled: batchKey.isNotEmpty,
      encode: (r) => r.toJson(),
      decode: (j) => AttendanceRegister.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final r = reg.data;
    final prefix = isAdmin ? '/admin' : '/tutor';
    final isCurrent = month.value == now;

    void openDay(int day) {
      if (r == null || batch == null) return;
      context.push(Uri(path: '$prefix/attendance', queryParameters: {'batchId': batch.id, 'date': r.dateOf(day)}).toString());
    }

    void openStudent(int row) {
      if (r == null || batch == null) return;
      final s = r.students[row];
      showAppSheet<void>(
        context,
        title: s.name,
        subtitle: '${batch.name} · ${r.monthLabel}',
        builder: (ctx) => RegisterStudentSummary(
          register: r,
          row: row,
          onProfile: () {
            Navigator.of(ctx).pop();
            context.push('$prefix/students/${s.id}');
          },
        ),
      );
    }

    void openCell(int row, int day) {
      if (r == null) return;
      final date = r.dateOf(day);
      showAppSheet<void>(
        context,
        title: r.students[row].name,
        subtitle: formatDisplayDateIST(date, 'EEEE, d MMM y'),
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppText(r.describe(row, day), variant: TextVariant.heading),
            if (date.compareTo(today) <= 0)
              AppButton(
                title: "Open this day's register",
                variant: ButtonVariant.outline,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  openDay(day);
                },
                icon: Icon(LucideIcons.clipboardCheck, size: 16, color: c.foreground),
              ),
          ],
        ),
      );
    }

    Future<void> export(String kind) async {
      if (r == null || batch == null || r.students.isEmpty) {
        toast.info('Nothing to export for this month');
        return;
      }
      if (exporting.value) return;
      exporting.value = true;
      final base = registerFileName(batch.name, r.year, r.month);
      try {
        if (kind == 'csv') {
          if (await shareTextFile(await _csv(r), '$base.csv', 'text/csv')) toast.success('Register exported');
        } else {
          final bytes = await buildRegisterPdf(r, batchName: batch.name, generatedOn: formatDisplayDateIST(today));
          if (kind == 'print') {
            await Printing.layoutPdf(name: '$base.pdf', format: PdfPageFormat.a4.landscape, onLayout: (_) async => bytes);
          } else {
            await Printing.sharePdf(bytes: bytes, filename: '$base.pdf', subject: 'Attendance register - ${batch.name} - ${r.monthLabel}');
          }
        }
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error(errorMessage(e, 'Could not export the register'));
      } finally {
        if (context.mounted) exporting.value = false;
      }
    }

    void exportMenu() => showAppSheet<void>(
      context,
      title: 'Export register',
      subtitle: batch == null || r == null ? null : '${batch.name} · ${r.monthLabel}',
      builder: (ctx) {
        Widget option(String kind, String title, String subtitle, IconData icon) => ListRow(
          title: title,
          subtitle: subtitle,
          left: Icon(icon, size: 20, color: c.primary),
          onTap: () {
            Navigator.of(ctx).pop();
            export(kind);
          },
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            option('pdf', 'Share PDF', 'A4 landscape, ready to print or send', LucideIcons.fileText),
            option('csv', 'Share CSV', 'Opens in Excel or Google Sheets', LucideIcons.sheet),
            option('print', 'Print', 'Send the PDF to a printer', LucideIcons.printer),
          ],
        );
      },
    );

    final controls = RegisterControls(
      batches: list,
      batchId: batchKey,
      onBatch: (v) => selected.value = v,
      monthLabel: registerMonthLabel(month.value.year, month.value.month),
      onPrev: () => month.value = shiftMonth(month.value.year, month.value.month, -1),
      // The register ends at the current month: there is nothing to show after it.
      onNext: isCurrent ? null : () => month.value = shiftMonth(month.value.year, month.value.month, 1),
      onThisMonth: isCurrent ? null : () => month.value = now,
    );

    Widget scrollable(Widget child, {Future<void> Function()? onRefresh}) => AppScreen(
      onRefresh: onRefresh,
      contentPadding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: child,
    );

    Widget content;
    if (batches.loading && batches.data == null) {
      content = scrollable(const SkeletonList(count: 5));
    } else if (batches.error != null && batches.data == null) {
      content = scrollable(
        ErrorState(error: batches.error, onRetry: batches.refetch),
        onRefresh: batches.refresh,
      );
    } else if (batch == null) {
      content = scrollable(
        EmptyState(
          title: isAdmin ? 'No active batches' : 'No batches assigned yet',
          description: isAdmin ? 'Create or reactivate a batch to see its register.' : 'Ask an admin to link you to a batch first.',
          icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
        ),
        onRefresh: batches.refresh,
      );
    } else if (reg.loading && r == null) {
      content = scrollable(const SkeletonList(count: 6));
    } else if (reg.error != null && r == null) {
      content = scrollable(
        ErrorState(error: reg.error, onRetry: reg.refetch),
        onRefresh: reg.refresh,
      );
    } else if (r == null || r.students.isEmpty) {
      content = scrollable(
        EmptyState(
          title: 'No students in this batch',
          description: 'Students appear here once they are enrolled or marked in ${registerMonthLabel(month.value.year, month.value.month)}.',
          icon: Icon(LucideIcons.clipboardList, size: 26, color: c.mutedForeground),
        ),
        onRefresh: reg.refresh,
      );
    } else {
      final pct = r.percent;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                AppText(
                  '${r.students.length} student${r.students.length == 1 ? '' : 's'} · ${r.classDays} class day${r.classDays == 1 ? '' : 's'}${pct == null ? '' : ' · $pct% attendance'}',
                  variant: TextVariant.label,
                ),
                if (reg.fromCache)
                  Row(
                    spacing: 6,
                    children: [
                      Icon(LucideIcons.cloudOff, size: 14, color: Palette.amber[600]),
                      const Expanded(
                        child: AppText('Offline · showing the last copy saved on this phone', variant: TextVariant.small, tone: TextTone.muted),
                      ),
                    ],
                  ),
                const RegisterLegend(),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: c.border),
          Expanded(
            child: AttendanceRegisterGrid(data: r, todayIso: today, onDayTap: openDay, onStudentTap: openStudent, onCellTap: openCell, onRefresh: reg.refresh),
          ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(
        context,
        ref,
        'Attendance Register',
        actions: [
          AppIconButton(
            label: 'Export register',
            onPressed: exporting.value ? null : exportMenu,
            icon: exporting.value
                ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.primary))
                : Icon(LucideIcons.share2, size: 20, color: c.foreground),
          ),
          const SizedBox(width: Spacing.xs),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm), child: controls),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}

/// Batch picker + month stepper (side by side from 600 dp, stacked on phones).
class RegisterControls extends ConsumerWidget {
  final List<RegisterBatch> batches;
  final String batchId;
  final ValueChanged<String> onBatch;
  final String monthLabel;
  final VoidCallback onPrev;
  final VoidCallback? onNext;
  final VoidCallback? onThisMonth;
  const RegisterControls({
    super.key,
    required this.batches,
    required this.batchId,
    required this.onBatch,
    required this.monthLabel,
    required this.onPrev,
    this.onNext,
    this.onThisMonth,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final select = AppSelect<String>(
      placeholder: 'Select a batch',
      value: batchId.isEmpty ? null : batchId,
      searchable: batches.length > 8,
      disabled: batches.isEmpty,
      options: [for (final b in batches) SelectOption(value: b.id, label: b.isActive ? '${b.name} - ${b.subject}' : '${b.name} - ${b.subject} (inactive)')],
      onChanged: onBatch,
    );
    final stepper = Container(
      constraints: const BoxConstraints(minHeight: kTouchTarget),
      decoration: BoxDecoration(
        color: c.card,
        border: Border.all(color: c.cardBorder),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Row(
        children: [
          AppIconButton(
            label: 'Previous month',
            onPressed: onPrev,
            icon: Icon(LucideIcons.chevronLeft, size: 20, color: c.foreground),
          ),
          Expanded(
            child: Semantics(
              button: onThisMonth != null,
              label: onThisMonth != null ? '$monthLabel. Back to this month' : monthLabel,
              excludeSemantics: true,
              child: InkWell(
                onTap: onThisMonth,
                child: Container(
                  constraints: const BoxConstraints(minHeight: kTouchTarget),
                  alignment: Alignment.center,
                  child: AppText(monthLabel, variant: TextVariant.label, maxLines: 1, textAlign: TextAlign.center),
                ),
              ),
            ),
          ),
          AppIconButton(
            label: 'Next month',
            onPressed: onNext,
            icon: Icon(LucideIcons.chevronRight, size: 20, color: onNext == null ? c.mutedForeground.withValues(alpha: 0.4) : c.foreground),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 600
          ? Row(
              spacing: Spacing.md,
              children: [
                Expanded(flex: 3, child: select),
                Expanded(flex: 2, child: stepper),
              ],
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [select, stepper]),
    );
  }
}

/// One student's month in words: totals, then every marked day (the painted grid's text twin).
class RegisterStudentSummary extends ConsumerWidget {
  final AttendanceRegister register;
  final int row;
  final VoidCallback? onProfile;
  const RegisterStudentSummary({super.key, required this.register, required this.row, this.onProfile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final r = register;
    final t = r.studentTotals[row];
    final pct = t.percent;
    Color fg(Map<int, Color> p) => isDark ? (p[300] ?? p[500]!) : p[700]!;
    Widget tile(String value, String label, Color color) => Container(
      constraints: const BoxConstraints(minWidth: 72),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText(value, variant: TextVariant.heading, color: color),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
    final days = [
      for (var d = 1; d <= r.days; d++)
        if (r.mark(row, d) != markNone || r.onLeave(row, d)) d,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            tile(
              pct == null ? '–' : '$pct%',
              'Attendance',
              pct == null
                  ? c.mutedForeground
                  : (pct >= 75
                        ? fg(Palette.green)
                        : pct >= 50
                        ? fg(Palette.amber)
                        : fg(Palette.red)),
            ),
            tile('${t.present}', 'Present', fg(Palette.green)),
            tile('${t.late}', t.lateMinutes > 0 ? 'Late · ${t.lateMinutes} min' : 'Late', fg(Palette.amber)),
            tile('${t.absent}', 'Absent', fg(Palette.red)),
            if (t.leave > 0) tile('${t.leave}', 'On leave', fg(Palette.violet)),
          ],
        ),
        if (days.isEmpty)
          const AppText('No marks this month.', variant: TextVariant.caption, tone: TextTone.muted)
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final d in days)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: AppText(formatDisplayDateIST(r.dateOf(d), 'EEE, d MMM'), variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                      ),
                      Flexible(
                        child: AppText(
                          r.describe(row, d),
                          variant: TextVariant.label,
                          maxLines: 1,
                          color: switch (r.cellLabel(row, d)) {
                            'P' => fg(Palette.green),
                            'L' => fg(Palette.amber),
                            'A' => fg(Palette.red),
                            _ => fg(Palette.violet),
                          },
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        if (onProfile != null)
          AppButton(
            title: 'Open student profile',
            variant: ButtonVariant.outline,
            onPressed: onProfile,
            icon: Icon(LucideIcons.user, size: 16, color: c.foreground),
          ),
      ],
    );
  }
}
