import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../auth/auth_provider.dart' show roleProvider;
import '../../components/announcements/announce_sheet.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart' show formatDisplayDate, formatRelativeTime, formatRupees, getDaysAgoIST, getStartOfMonthIST, monthNames;
import '../../lib/files.dart';
import '../../lib/payment_status.dart';
import '../../lib/report_cards_api.dart' show recentReportMonths, reportCardPdfPath;
import '../../lib/tuition_dues.dart';
import '../../lib/whatsapp.dart';
import '../../models/attendance.dart' show formatLateMinutes;
import '../../models/payment.dart';
import '../../models/profile.dart';
import '../../navigation/router.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/admin_data.dart';
import 'components/family_notify.dart';
import 'payments/ledger_row.dart';
import 'payments/payments_common.dart';
import 'payments/proof_preview_sheet.dart';
import 'payments/record_payment_sheet.dart';
import 'payments/fee_start_sheet.dart';

typedef _Row = Map<String, dynamic>;
typedef Student360Data = Map<String, dynamic>;

const _profileColumns =
    'id, email, full_name, role, is_active, phone, father_name, father_phone, mother_name, mother_phone, address, date_of_birth, avatar_url, created_at';

List<_Row> _rows(Object? v) => [
  for (final e in (v as List?) ?? const [])
    if (e is Map) _Row.from(e),
];
_Row? _map(Object? v) => v is Map
    ? _Row.from(v)
    : v is List && v.isNotEmpty && v.first is Map
    ? _Row.from(v.first as Map)
    : null;

/// Attendance change log: `attendance_changes` (new audit table) or, before it lands, the older `attendance_history`.
Future<_Row?> _loadChanges(String id) async {
  for (final table in const ['attendance_changes', 'attendance_history']) {
    try {
      final rows = await supabase.from(table).select('*').eq('student_id', id).limit(30);
      return {'table': table, 'rows': rows};
    } catch (e) {
      if (!isMissingTable(e)) return null;
    }
  }
  return null;
}

/// Everything on the page in one parallel round (+ one names lookup for the change log). Every list is bounded:
/// attendance to 120 days, marks / leaves / doubts to the latest few, payments to 20 years of months.
/// [tutorView]: a tutor reads only what RLS shows for their own batches, so the fee ledger is optional too
/// (`payments: null` hides the fee sections instead of failing the page).
Future<Student360Data> loadStudent360(String id, {bool tutorView = false}) async {
  final payments = supabase.from('payments').select(adminPaymentColumns).eq('student_id', id).order('created_at', ascending: false).limit(240);
  final r = await Future.wait<Object?>([
    supabase.from('profiles').select(_profileColumns).eq('id', id).maybeSingle(),
    optional(supabase.from('parent_student').select('relationship, is_primary, parent:profiles!parent_id(id, full_name, email, phone)').eq('student_id', id)),
    optional(supabase.from('enrollments').select('batch_id, enrolled_at, batch:batches(name, subject, is_active)').eq('student_id', id).eq('is_active', true)),
    optional(
      withOptionalColumn(
        'late_minutes',
        (x) => supabase
            .from('attendance')
            .select('id, date, status, batch_id, notes$x')
            .eq('student_id', id)
            .gte('date', getDaysAgoIST(120))
            .order('date', ascending: false)
            .limit(200),
      ),
    ),
    optional(
      supabase
          .from('marks')
          .select('id, score, created_at, exam:exams(name, total_marks, exam_date)')
          .eq('student_id', id)
          .order('created_at', ascending: false)
          .limit(12),
    ),
    tutorView ? optional(payments) : payments,
    optional(
      supabase
          .from('leave_requests')
          .select('id, start_date, end_date, reason, status, created_at')
          .eq('student_id', id)
          .order('created_at', ascending: false)
          .limit(10),
    ),
    optional(
      supabase
          .from('doubts')
          .select('id, question, subject, status, first_response_at, created_at')
          .eq('student_id', id)
          .order('created_at', ascending: false)
          .limit(10),
    ),
    _loadChanges(id),
  ]);
  final profile = r[0] as _Row?;
  if (profile == null) throw Exception('Student not found');
  final changes = r[8] as _Row?;
  final changers = {for (final row in _rows(changes?['rows'])) ?row['changed_by'] as String?};
  final names = <String, String>{};
  if (changers.isNotEmpty) {
    final people = await optional(supabase.from('profiles').select('id, full_name, email').inFilter('id', changers.toList()));
    for (final p in people ?? const <_Row>[]) {
      final n = (p['full_name'] as String?)?.trim() ?? '';
      names[p['id'] as String] = n.isNotEmpty ? n : (p['email'] ?? 'Staff').toString();
    }
  }
  return {
    'profile': profile,
    'parents': r[1],
    'batches': r[2],
    'attendance': r[3],
    'marks': r[4],
    'payments': r[5],
    'leaves': r[6],
    'doubts': r[7],
    'changes': changes,
    'names': names,
  };
}

/// Month-to-date attendance: attended = present + late (as the student / tutor views count it).
({int total, int attended, int late, int lateMinutes, int absent}) monthAttendance(List<Map<String, dynamic>> rows, String monthStart) {
  var total = 0, attended = 0, late = 0, lateMinutes = 0, absent = 0;
  for (final a in rows) {
    if (((a['date'] as String?) ?? '').compareTo(monthStart) < 0) continue;
    total++;
    switch (a['status']) {
      case 'present':
        attended++;
      case 'late':
        attended++;
        late++;
        lateMinutes += (a['late_minutes'] as num?)?.toInt() ?? 0;
      case 'absent':
        absent++;
    }
  }
  return (total: total, attended: attended, late: late, lateMinutes: lateMinutes, absent: absent);
}

/// "Student 360": profile, family, batches, attendance, marks, fees, leaves, doubts, report cards and the
/// attendance change log on one page. Routes: /admin/students/:id and, for a tutor's own students,
/// /tutor/students/:id.
class AdminStudent360Screen extends HookConsumerWidget {
  final String studentId;

  /// Tutor's view: admin-only actions (exempting months, deleting / waiving fees) are left out, links stay
  /// under `/tutor`, and sections RLS does not let a tutor read are hidden. Null = from the signed-in role.
  final bool? tutorView;
  const AdminStudent360Screen({super.key, required this.studentId, this.tutorView});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final layout = useLayout();
    final tutor = tutorView ?? ref.watch(roleProvider) != UserRole.admin;
    final prefix = tutor ? '/tutor' : '/admin';
    final q = useAsyncData<_Row>(
      () => loadStudent360(studentId, tutorView: tutor),
      cacheKey: '${tutor ? 'tutor' : 'admin'}-student360:$studentId',
      keys: [studentId, tutor],
      decode: (j) => _Row.from(j as Map),
    );
    final d = q.data;
    final profile = useMemoized(() => d == null ? null : Profile.fromJson(_Row.from(d['profile'] as Map)), [d]);
    final payments = useMemoized(() => [for (final p in _rows(d?['payments'])) Payment.fromJson(p)], [d]);
    // Null payments = not readable for this viewer: no ledger, rather than a ledger that shows every month as due.
    final feesReadable = d?['payments'] != null;
    final dues = useMemoized(
      () => profile == null || !feesReadable
          ? null
          : StudentDuesItem(
              student: profile,
              payments: payments,
              dues: computeStudentDues(profile.createdAt, [for (final p in payments) p.raw], DateTime.now().year),
            ),
      [profile, payments],
    );
    final history = useWindowed(payments, pageSize: 8);
    final attendance = _rows(d?['attendance']);
    final month = useMemoized(() => monthAttendance(attendance, getStartOfMonthIST()), [d]);

    Future<void> recordFee({int? month, int? year, int? amountPaise}) async {
      final p = profile;
      if (p == null) return;
      final changed = await showRecordPaymentSheet(context, students: [p], studentId: p.id, month: month, year: year, amountPaise: amountPaise, tutor: tutor);
      if (changed == true) await q.refetch();
    }

    /// Opens the announcement composer for this family, prefilled with [alert] (null = a blank message).
    Future<void> notifyFamily([FamilyAlert? alert]) async {
      final p = profile;
      if (p == null) return;
      await showAnnounceSheet(
        context,
        recipients: familyRecipients([p.id]),
        audienceLabel: familiesLabel(1, name: p.fullName),
        title: alert?.title,
        message: alert?.message,
        type: alert?.type ?? 'announcement',
        link: alert?.link,
      );
    }

    Future<bool> verify(Payment p, [String status = 'paid']) async {
      try {
        await setPaymentVerification(p, status);
        toast.success(status == 'paid' ? 'Payment verified & marked paid!' : 'Payment marked as failed/rejected');
        await q.refetch();
        return true;
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to update payment verification'));
        return false;
      }
    }

    /// Reasons that apply to this student right now come first; with nothing to flag the composer opens blank.
    Future<void> openNotify() async {
      final s = profile;
      if (s == null) return;
      final monthName = monthNames[DateTime.now().month - 1];
      final pctNow = month.total > 0 ? (month.attended / month.total * 100).round() : null;
      final owed = dues?.dues;
      final options = [
        if (pctNow != null && pctNow < 75)
          FamilyAlertOption(
            label: 'Low attendance',
            detail: '$pctNow% in $monthName (${month.attended} of ${month.total} classes)',
            icon: LucideIcons.calendarX,
            alert: lowAttendanceAlert(name: s.fullName, month: monthName, percent: pctNow, attended: month.attended, total: month.total),
          ),
        if (month.late >= 3)
          FamilyAlertOption(
            label: 'Coming late',
            detail: 'Late ${month.late} times in $monthName',
            icon: LucideIcons.clock,
            alert: lateArrivalAlert(name: s.fullName, month: monthName, times: month.late),
          ),
        if (owed != null && owed.unpaidMonths.isNotEmpty)
          FamilyAlertOption(
            label: 'Fees due',
            detail: '${formatRupees(owed.totalDuePaise)} for ${owed.unpaidMonths.length} month${owed.unpaidMonths.length == 1 ? '' : 's'}',
            icon: LucideIcons.wallet,
            alert: feesDueAlert(
              name: s.fullName,
              months: owed.unpaidMonths.map((m) => '${m.monthName.substring(0, 3)} ${m.year}').join(', '),
              total: formatRupees(owed.totalDuePaise),
            ),
          ),
        const FamilyAlertOption(label: 'General message', detail: 'Write your own', icon: LucideIcons.megaphone),
      ];
      if (options.length == 1) return notifyFamily();
      final picked = await showAppSheet<int>(
        context,
        title: 'Notify family',
        subtitle: 'What is this about? You can edit the message before sending.',
        builder: (sheet) => FamilyAlertPicker(options: options, onPick: (i) => Navigator.of(sheet).pop(i)),
      );
      if (picked != null && context.mounted) await notifyFamily(options[picked].alert);
    }

    Future<void> call(String phone) async {
      if (!await launchUrl(Uri(scheme: 'tel', path: phone))) toast.error('Could not start a call on this device');
    }

    Future<void> whatsapp(String phone, String name) async {
      if (!await openWhatsApp(phone, 'Hello $name, this is SVR Tuition.')) toast.error('Could not open WhatsApp on this device');
    }

    Widget contact(String label, String? name, String? phone) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
      child: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(nz(name) ? name! : label, variant: TextVariant.label, maxLines: 1),
                AppText([label, if (nz(phone)) phone!].join(' · '), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
              ],
            ),
          ),
          if (nz(phone)) ...[
            AppIconButton(
              label: 'Call ${nz(name) ? name : label}',
              size: 40,
              onPressed: () => call(phone!),
              icon: Icon(LucideIcons.phone, size: 18, color: c.primary),
            ),
            AppIconButton(
              label: 'WhatsApp ${nz(name) ? name : label}',
              size: 40,
              onPressed: () => whatsapp(phone!, nz(name) ? name! : label),
              icon: Icon(LucideIcons.messageCircle, size: 18, color: Palette.green[600]),
            ),
          ],
        ],
      ),
    );

    Widget body;
    if (d == null || profile == null) {
      body = q.error != null ? ErrorState(error: q.error, onRetry: q.refetch) : const SkeletonList(count: 5, lines: 3);
    } else {
      final s = profile;
      final parents = _rows(d['parents']);
      final batches = _rows(d['batches']);
      final marks = _rows(d['marks']);
      final leaves = _rows(d['leaves']);
      final doubts = _rows(d['doubts']);
      final changes = d['changes'] as Map?;
      final names = Map<String, String>.from((d['names'] as Map?) ?? const {});
      final pct = month.total > 0 ? (month.attended / month.total * 100).round() : null;
      final pctColor = pct == null
          ? c.mutedForeground
          : pct >= 75
          ? Palette.green[600]!
          : pct >= 60
          ? Palette.amber[600]!
          : Palette.red[600]!;
      final scores = [
        for (final m in marks.reversed)
          () {
            final e = _map(m['exam']);
            final total = (e?['total_marks'] as num?)?.toDouble() ?? 0;
            return (name: (e?['name'] as String?) ?? 'Exam', pct: total > 0 ? ((m['score'] as num?)?.toDouble() ?? 0) / total * 100 : null);
          }(),
      ].where((m) => m.pct != null).toList();
      final avg = scores.isEmpty ? null : (scores.fold<double>(0, (a, m) => a + m.pct!) / scores.length).round();

      final cards = <Widget>[
        // Attendance
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(
                title: 'Attendance',
                subtitle: '${monthNames[DateTime.now().month - 1]} so far',
                right: AppButton(
                  title: 'Register',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: () => context.push('$prefix/attendance'),
                  icon: Icon(LucideIcons.clipboardCheck, size: 15, color: c.foreground),
                ),
              ),
              KeyValue(label: 'Classes marked', value: '${month.total}'),
              KeyValue(label: 'Absent', value: '${month.absent}'),
              KeyValue(
                label: 'Late',
                value: month.late == 0 ? '0' : '${month.late}${month.lateMinutes > 0 ? ' · ${formatLateMinutes(month.lateMinutes)} total' : ''}',
              ),
              if (attendance.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.only(top: Spacing.md, bottom: Spacing.xs),
                  child: AppText('Recent', variant: TextVariant.label),
                ),
                for (final a in attendance.take(8))
                  Padding(
                    key: ValueKey(a['id'] ?? a['date']),
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: AppText(formatDisplayDate(a['date'], 'EEE, d MMM'), variant: TextVariant.small)),
                        AppBadge(
                          label: a['status'] == 'late' && ((a['late_minutes'] as num?)?.toInt() ?? 0) > 0
                              ? 'Late · ${formatLateMinutes((a['late_minutes'] as num).toInt())}'
                              : _cap((a['status'] ?? '').toString()),
                          tone: switch (a['status']) {
                            'present' => BadgeTone.success,
                            'late' => BadgeTone.warning,
                            'absent' => BadgeTone.destructive,
                            _ => BadgeTone.neutral,
                          },
                        ),
                      ],
                    ),
                  ),
              ] else
                const AppText('No attendance in the last 120 days.', variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
        ),
        // Fees (hidden when this viewer cannot read the ledger)
        if (feesReadable)
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(
                title: 'Fees',
                subtitle: dues == null ? null : 'Paid so far: ${formatRupees(dues.dues.totalPaidPaise)}',
                right: AppButton(
                  title: 'Record',
                  size: ButtonSize.sm,
                  onPressed: () => recordFee(),
                  icon: const Icon(LucideIcons.plus, size: 15, color: Palette.white),
                ),
              ),
              if (dues != null)
                LedgerRow(
                  item: dues,
                  isLast: payments.isEmpty,
                  onRecord: (_, m, y, amount) => recordFee(month: m, year: y, amountPaise: amount),
                  onReviewProof: (p, name) =>
                      showProofPreviewSheet(context, url: p.proofUrl ?? '', studentName: name, amount: p.amount, payment: p, verify: verify),
                  onNotify: openNotify,
                  // Exempting months writes zero-amount waivers: admin only.
                  onSetStartMonth: tutor ? null : () async {
                    final applied = await showFeeStartSheet(
                      context,
                      studentId: s.id,
                      studentName: studentLabel(s),
                      currentYear: DateTime.now().year,
                      payments: payments,
                    );
                    if (applied == true) await q.refetch();
                  },
                  onRemind: () {
                    final phone = familyPhone(s);
                    if (phone == null) {
                      toast.error('No phone number found on this student profile');
                      return;
                    }
                    final list = dues.dues.unpaidMonths.map((m) => '${m.monthName} ${m.year}').join(', ');
                    openWhatsApp(
                      phone,
                      'Dear Parent, SVR Tuition fee for ${studentLabel(s)} is pending for: $list (Total: ${formatRupees(dues.dues.totalDuePaise)}). Open SVR Tuition app → Fee Status → Pay. Thank you!',
                    );
                  },
                ),
              if (payments.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.only(top: Spacing.md, bottom: Spacing.xs),
                  child: AppText('History', variant: TextVariant.label),
                ),
                for (final p in history.visible)
                  Padding(
                    key: ValueKey(p.id),
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(
                          child: AppText(
                            [
                              if (p.month != null && p.month! >= 1 && p.month! <= 12) '${monthNames[p.month! - 1].substring(0, 3)} ${p.year ?? ''}',
                              paymentMethodLabel(p.paymentMethod),
                              formatDisplayDate(p.paidAt ?? p.createdAt),
                            ].join(' · '),
                            variant: TextVariant.small,
                            maxLines: 2,
                          ),
                        ),
                        AppText(formatRupees(p.amount), variant: TextVariant.small, fontWeight: FontWeight.w700),
                        AppBadge(label: formatPaymentStatusLabel(rawStatus(p)), tone: statusTone[normalizePaymentStatus(rawStatus(p))] ?? BadgeTone.neutral),
                      ],
                    ),
                  ),
                ShowMore(remaining: history.remaining, pageSize: history.pageSize, onTap: history.showMore),
              ],
            ],
          ),
        ),
        // Marks trend
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(title: 'Marks trend', subtitle: avg == null ? 'No graded exams yet' : 'Average $avg% over the last ${scores.length} exam(s)'),
              if (scores.isNotEmpty) MarksTrendBars(points: [for (final m in scores) (label: m.name, pct: m.pct!)]),
            ],
          ),
        ),
        // Family
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CardHeader(title: 'Family'),
              if (nz(s.phone)) contact('Student', s.fullName, s.phone),
              for (final l in parents)
                () {
                  final p = _map(l['parent']);
                  return contact(
                    '${_cap((l['relationship'] ?? 'parent').toString())}${l['is_primary'] == true ? ' · primary' : ''}',
                    p?['full_name'] as String?,
                    p?['phone'] as String?,
                  );
                }(),
              if (nz(s.fatherName) || nz(s.fatherPhone)) contact('Father', s.fatherName, s.fatherPhone),
              if (nz(s.motherName) || nz(s.motherPhone)) contact('Mother', s.motherName, s.motherPhone),
              if (!nz(s.phone) && parents.isEmpty && !nz(s.fatherPhone) && !nz(s.motherPhone))
                const AppText('No family contacts on file.', variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
        ),
        // Batches
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(title: 'Batches (${batches.length})'),
              if (batches.isEmpty) const AppText('Not enrolled in any batch.', variant: TextVariant.small, tone: TextTone.muted),
              for (final e in batches)
                () {
                  final b = _map(e['batch']);
                  return Padding(
                    key: ValueKey(e['batch_id']),
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(LucideIcons.layers, size: 16, color: c.mutedForeground),
                        Expanded(
                          child: AppText(
                            [(b?['name'] ?? 'Batch').toString(), if (nz(b?['subject'] as String?)) b!['subject'] as String].join(' · '),
                            variant: TextVariant.small,
                            maxLines: 2,
                          ),
                        ),
                        AppText('since ${formatDisplayDate(e['enrolled_at'], 'MMM y')}', variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  );
                }(),
            ],
          ),
        ),
        // Leaves
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(
                title: 'Leave requests',
                right: AppButton(title: 'Review', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => context.push('$prefix/leave-approvals')),
              ),
              if (leaves.isEmpty) const AppText('No leave requests.', variant: TextVariant.small, tone: TextTone.muted),
              for (final l in leaves)
                Padding(
                  key: ValueKey(l['id']),
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: AppText(
                          '${formatDisplayDate(l['start_date'], 'd MMM')} – ${formatDisplayDate(l['end_date'], 'd MMM y')} · ${l['reason'] ?? ''}',
                          variant: TextVariant.small,
                          maxLines: 2,
                        ),
                      ),
                      AppBadge(
                        label: _cap((l['status'] ?? '').toString()),
                        tone: switch (l['status']) {
                          'approved' => BadgeTone.success,
                          'pending' => BadgeTone.warning,
                          'rejected' => BadgeTone.destructive,
                          _ => BadgeTone.neutral,
                        },
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        // Doubts
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CardHeader(title: 'Doubts'),
              if (doubts.isEmpty) const AppText('No doubts asked.', variant: TextVariant.small, tone: TextTone.muted),
              for (final x in doubts)
                InkWell(
                  key: ValueKey(x['id']),
                  onTap: () => context.pushShared('doubts/${x['id']}'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: AppText((x['question'] ?? '').toString(), variant: TextVariant.small, maxLines: 2)),
                        AppBadge(
                          label: x['status'] == 'resolved'
                              ? 'Resolved'
                              : x['first_response_at'] == null
                              ? 'Unanswered'
                              : 'Open',
                          tone: x['status'] == 'resolved'
                              ? BadgeTone.success
                              : x['first_response_at'] == null
                              ? BadgeTone.destructive
                              : BadgeTone.warning,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        // Report cards
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CardHeader(title: 'Report cards', subtitle: 'Monthly PDF built by the server'),
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  for (final m in recentReportMonths(DateTime.now(), count: 6).skip(1))
                    AppButton(
                      title: m.label,
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: () async {
                        try {
                          await openFile(reportCardPdfPath(s.id, m));
                        } catch (e) {
                          toast.error('Could not open the report card', errorMessage(e));
                        }
                      },
                      icon: Icon(LucideIcons.fileText, size: 15, color: c.foreground),
                    ),
                ],
              ),
            ],
          ),
        ),
        // Attendance change log (a tutor who cannot read it gets no card instead of a placeholder)
        if (!tutor || changes != null)
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CardHeader(title: 'Attendance changes', subtitle: 'Edits made to already-marked days'),
              if (changes == null)
                const AppText('The attendance change log is not available yet.', variant: TextVariant.small, tone: TextTone.muted)
              else if (_rows(changes['rows']).isEmpty)
                const AppText('No changes recorded.', variant: TextVariant.small, tone: TextTone.muted)
              else
                for (final ch in _sortedChanges(_rows(changes['rows'])).take(15))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: AppText(
                      [
                        formatDisplayDate(ch['date'] ?? ch['attendance_date'], 'd MMM'),
                        '${_cap((ch['old_status'] ?? '—').toString())} → ${_cap((ch['new_status'] ?? ch['status'] ?? '—').toString())}',
                        if (ch['changed_by'] != null) 'by ${names[ch['changed_by']] ?? 'staff'}',
                        if (_changedAt(ch) != null) formatRelativeTime(_changedAt(ch)!),
                      ].join(' · '),
                      variant: TextVariant.small,
                      maxLines: 2,
                    ),
                  ),
            ],
          ),
        ),
      ];

      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                Row(
                  spacing: Spacing.md,
                  children: [
                    Avatar(name: s.fullName, email: s.email, url: s.avatarUrl, size: 56),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          AppText(studentLabel(s), variant: TextVariant.heading, maxLines: 2),
                          AppText(s.email, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                          AppText(
                            ['Joined ${formatDisplayDate(s.createdAt)}', if (nz(s.dateOfBirth)) 'DOB ${formatDisplayDate(s.dateOfBirth)}'].join(' · '),
                            variant: TextVariant.small,
                            tone: TextTone.muted,
                          ),
                        ],
                      ),
                    ),
                    AppBadge(label: s.isActive ? 'Active' : 'Inactive', tone: s.isActive ? BadgeTone.success : BadgeTone.destructive),
                  ],
                ),
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: Spacing.sm,
                  children: [
                    AppButton(
                      title: 'Record fee',
                      size: ButtonSize.sm,
                      onPressed: () => recordFee(),
                      icon: const Icon(LucideIcons.indianRupee, size: 15, color: Palette.white),
                    ),
                    AppButton(
                      title: 'Attendance',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: () => context.push('$prefix/attendance'),
                      icon: Icon(LucideIcons.clipboardCheck, size: 15, color: c.foreground),
                    ),
                    AppButton(
                      title: 'Notify family',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: openNotify,
                      icon: Icon(LucideIcons.bellRing, size: 15, color: c.foreground),
                    ),
                    if (familyPhone(s) != null)
                      AppButton(
                        title: 'WhatsApp family',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        onPressed: () => whatsapp(familyPhone(s)!, 'Parent'),
                        icon: Icon(LucideIcons.messageCircle, size: 15, color: Palette.green[600]),
                      ),
                  ],
                ),
              ],
            ),
          ),
          StatGrid(
            gap: Spacing.sm,
            children: [
              StatTile(
                label: 'Attendance (month)',
                value: pct == null ? '—' : '$pct%',
                color: pctColor,
                icon: Icon(LucideIcons.calendarCheck, size: 20, color: pctColor),
                sub: '${month.attended}/${month.total} classes',
              ),
              StatTile(
                label: 'Late (month)',
                value: month.late,
                color: Palette.amber[600],
                icon: Icon(LucideIcons.clock, size: 20, color: Palette.amber[600]),
                sub: month.lateMinutes > 0 ? formatLateMinutes(month.lateMinutes) : null,
              ),
              if (feesReadable)
              StatTile(
                label: 'Fee dues',
                value: formatRupees(dues?.dues.totalDuePaise ?? 0),
                color: (dues?.dues.totalDuePaise ?? 0) > 0 ? Palette.red[600] : Palette.emerald[600],
                icon: Icon(LucideIcons.wallet, size: 20, color: (dues?.dues.totalDuePaise ?? 0) > 0 ? Palette.red[600] : Palette.emerald[600]),
                sub: (dues?.dues.unpaidMonths.length ?? 0) > 0 ? '${dues!.dues.unpaidMonths.length} month(s) unpaid' : 'All clear',
              ),
              StatTile(
                label: 'Average score',
                value: avg == null ? '—' : '$avg%',
                color: Palette.indigo[600],
                icon: Icon(LucideIcons.chartLine, size: 20, color: Palette.indigo[600]),
                sub: '${scores.length} exam(s)',
              ),
            ],
          ),
          // Tablets: two card columns; phones: one.
          if (layout.isTablet)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.md,
              children: [
                for (final col in [0, 1])
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Spacing.md,
                      children: [for (var i = col; i < cards.length; i += 2) cards[i]],
                    ),
                  ),
              ],
            )
          else
            ...cards,
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Student profile'),
      body: AppScreen(onRefresh: q.refresh, refreshing: q.refreshing, child: body),
    );
  }
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).replaceAll('_', ' ');

String? _changedAt(_Row r) => (r['changed_at'] ?? r['created_at']) as String?;

List<_Row> _sortedChanges(List<_Row> rows) => [...rows]..sort((a, b) => (_changedAt(b) ?? '').compareTo(_changedAt(a) ?? ''));

/// Exam percentages oldest → newest as bars (no chart library, no CustomPaint): cheap on every tier.
class MarksTrendBars extends ConsumerWidget {
  final List<({String label, double pct})> points;
  const MarksTrendBars({super.key, required this.points});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    Color tint(double p) => p >= 75
        ? Palette.green[500]!
        : p >= 50
        ? Palette.amber[500]!
        : Palette.red[500]!;
    return RepaintBoundary(
      child: SizedBox(
        height: 120,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 6,
          children: [
            for (final p in points)
              Expanded(
                child: Semantics(
                  label: '${p.label}: ${p.pct.round()}%',
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    spacing: 2,
                    children: [
                      FittedBox(
                        child: AppText('${p.pct.round()}', variant: TextVariant.small, tone: TextTone.muted),
                      ),
                      Flexible(
                        child: FractionallySizedBox(
                          heightFactor: (p.pct.clamp(4, 100)) / 100,
                          child: Container(
                            decoration: BoxDecoration(color: tint(p.pct), borderRadius: BorderRadius.circular(4)),
                          ),
                        ),
                      ),
                      Container(height: 1, color: c.border),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
