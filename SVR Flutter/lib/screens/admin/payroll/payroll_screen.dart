import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/approvals.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatDisplayDate, formatRupees, getTodayIST, monthNames;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../payments/finance_math.dart' show parseRupeesToPaise;
import 'pay_rules_screen.dart';
import 'payroll_data.dart';
import 'payroll_engine.dart';
import 'payslip_pdf.dart';

/// Admin › Tutor Payroll: pay rules → monthly run calculated from attendance registers (draft) → adjustments →
/// approve → mark each tutor paid (books a 'salary' expense, so Finance P&L includes it) → payslip PDFs.
class PayrollScreen extends HookConsumerWidget {
  const PayrollScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final today = DateTime.parse(getTodayIST());
    // Salaries are usually run for the month that just ended.
    final period = useState((year: today.month == 1 ? today.year - 1 : today.year, month: today.month == 1 ? 12 : today.month - 1));
    final data = useAsyncData(() => loadPayrollMonth(period.value.year, period.value.month), keys: [period.value]);
    final busy = useState<String?>(null);
    final label = '${monthNames[period.value.month - 1]} ${period.value.year}';

    Future<void> run(String key, Future<void> Function() action) async {
      if (busy.value != null) return;
      busy.value = key;
      try {
        await action();
      } catch (e) {
        if (isMissingSchema(e)) {
          toast.error('Payroll is not set up yet', 'Run $payrollMigration in Supabase first.');
        } else {
          toast.error('Payroll action failed', errorMessage(e));
        }
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> calculate() => run('calc', () async {
          final existing = data.data?.run;
          if (existing != null &&
              !await confirm(context, 'Recalculate $label from attendance and the current pay rules? Adjustments you added are kept.', title: 'Recalculate payroll', confirmLabel: 'Recalculate')) {
            return;
          }
          final warnings = await calculatePayroll(period.value.year, period.value.month);
          await data.refetch();
          if (warnings.isEmpty) {
            toast.success('Payroll calculated', 'Review each tutor, add bonuses or deductions, then approve.');
          } else {
            toast.info('Payroll calculated with ${warnings.length} note${warnings.length == 1 ? '' : 's'}', warnings.first);
          }
        });

    Future<void> setStatus(String status) => run(status, () async {
          final r = data.data?.run;
          if (r == null) return;
          final ok = await confirm(
            context,
            status == 'approved'
                ? 'Approve the $label payroll (${formatRupees(data.data?.totalNet ?? 0)})? Amounts lock and tutors can see their payslips.'
                : 'Reopen the $label payroll for changes? Tutors stop seeing it until you approve again.',
            title: status == 'approved' ? 'Approve payroll' : 'Reopen payroll',
            confirmLabel: status == 'approved' ? 'Approve' : 'Reopen',
          );
          if (!ok) return;
          await setRunStatus(r.id, status);
          await data.refetch();
          toast.success(status == 'approved' ? 'Payroll approved' : 'Payroll reopened', status == 'approved' ? 'Now mark each tutor paid as you pay them.' : 'You can recalculate and edit adjustments.');
        });

    Future<void> remove() => run('delete', () async {
          final r = data.data?.run;
          if (r == null) return;
          if (!await confirm(context, 'Delete the draft $label payroll? You can calculate it again any time.', title: 'Delete draft', confirmLabel: 'Delete', destructive: true)) return;
          await deleteRun(r.id);
          await data.refetch();
          toast.success('Draft deleted');
        });

    Future<void> notify() => run('notify', () async {
          final r = data.data?.run;
          if (r == null) return;
          final n = data.data?.lines.length ?? 0;
          if (!await confirm(context, 'Tell $n tutor${n == 1 ? '' : 's'} their $label payslip is ready (app notification)?', title: 'Notify tutors', confirmLabel: 'Notify')) return;
          final res = await api<Map<String, dynamic>>('/api/admin/payroll/notify', method: 'POST', body: {'runId': r.id}, timeout: const Duration(seconds: 75));
          toast.success('Tutors notified', '${res['notified'] ?? n} tutor${n == 1 ? '' : 's'} told their payslip is ready.');
        });

    void openLine(PayrollLineRow line) {
      final r = data.data?.run;
      if (r == null) return;
      showAppSheet<void>(
        context,
        title: line.tutorName,
        subtitle: label,
        builder: (_) => PayrollLineSheet(run: r, line: line, onChanged: data.refetch),
      );
    }

    void shiftMonth(int delta) {
      final m = period.value.month + delta;
      final y = period.value.year + (m < 1 ? -1 : (m > 12 ? 1 : 0));
      final next = (year: y, month: (m - 1) % 12 + 1);
      if (next.year * 12 + next.month > today.year * 12 + today.month) return;
      period.value = next;
    }

    Widget body;
    if (data.error != null && isMissingSchema(data.error)) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: SetupNeededState(migration: payrollMigration, feature: 'Tutor payroll', onRetry: data.refetch));
    } else if (data.error != null && data.data == null) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(error: data.error, onRetry: data.refetch));
    } else if (data.data == null) {
      body = const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList());
    } else {
      body = PayrollView(
        label: label,
        month: data.data!,
        busy: busy.value,
        canGoForward: period.value.year * 12 + period.value.month < today.year * 12 + today.month,
        onPrev: () => shiftMonth(-1),
        onNext: () => shiftMonth(1),
        onCalculate: calculate,
        onApprove: () => setStatus('approved'),
        onReopen: () => setStatus('draft'),
        onDelete: remove,
        onNotify: notify,
        onOpen: openLine,
        onRefresh: data.refresh,
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Tutor Payroll', actions: [
        AppIconButton(
          icon: const Icon(LucideIcons.slidersHorizontal, size: 20),
          accessibilityLabel: 'Pay rules',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PayRulesScreen())),
        ),
      ]),
      body: body,
    );
  }
}

/// The payroll month (stateless; layout-tested).
class PayrollView extends ConsumerWidget {
  final String label;
  final PayrollMonth month;
  final String? busy;
  final bool canGoForward;
  final VoidCallback onPrev, onNext, onCalculate, onApprove, onReopen, onDelete, onNotify;
  final void Function(PayrollLineRow) onOpen;
  final Future<void> Function() onRefresh;
  const PayrollView({
    super.key,
    required this.label,
    required this.month,
    required this.busy,
    required this.canGoForward,
    required this.onPrev,
    required this.onNext,
    required this.onCalculate,
    required this.onApprove,
    required this.onReopen,
    required this.onDelete,
    required this.onNotify,
    required this.onOpen,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final run = month.run;
    final lines = month.lines;
    final status = run?.status;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              Row(
                children: [
                  AppIconButton(icon: const Icon(LucideIcons.chevronLeft, size: 20), accessibilityLabel: 'Previous month', onPressed: onPrev),
                  Expanded(child: AppText(label, variant: TextVariant.heading, textAlign: TextAlign.center, maxLines: 1)),
                  AppIconButton(icon: const Icon(LucideIcons.chevronRight, size: 20), accessibilityLabel: 'Next month', onPressed: canGoForward ? onNext : null),
                ],
              ),
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AppBadge(
                    label: switch (status) { 'draft' => 'Draft', 'approved' => 'Approved', 'paid' => 'All paid', _ => 'Not calculated' },
                    tone: switch (status) { 'draft' => BadgeTone.warning, 'approved' => BadgeTone.info, 'paid' => BadgeTone.success, _ => BadgeTone.neutral },
                  ),
                  if (run != null) AppText('${month.paidCount}/${lines.length} paid', variant: TextVariant.caption, tone: TextTone.muted),
                ],
              ),
              if (run != null)
                StatGrid(children: [
                  StatTile(label: 'Total payroll', value: formatRupees(month.totalNet), icon: const Icon(LucideIcons.wallet, size: 18)),
                  StatTile(label: 'Paid so far', value: formatRupees(month.paidNet), icon: const Icon(LucideIcons.circleCheck, size: 18)),
                  StatTile(label: 'Classes', value: '${lines.fold(0, (s, l) => s + l.classes)}', icon: const Icon(LucideIcons.bookOpen, size: 18)),
                ]),
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  if (run == null || run.isDraft)
                    AppButton(
                      title: run == null ? 'Calculate payroll' : 'Recalculate',
                      icon: const Icon(LucideIcons.calculator, size: 16),
                      loading: busy == 'calc',
                      disabled: busy != null,
                      onPressed: onCalculate,
                    ),
                  if (run != null && run.isDraft && lines.isNotEmpty)
                    AppButton(title: 'Approve', variant: ButtonVariant.success, icon: const Icon(LucideIcons.badgeCheck, size: 16), loading: busy == 'approved', disabled: busy != null, onPressed: onApprove),
                  if (status == 'approved') ...[
                    AppButton(title: 'Notify tutors', variant: ButtonVariant.outline, icon: const Icon(LucideIcons.bellRing, size: 16), loading: busy == 'notify', disabled: busy != null, onPressed: onNotify),
                    if (month.paidCount == 0)
                      AppButton(title: 'Reopen', variant: ButtonVariant.ghost, icon: const Icon(LucideIcons.lockOpen, size: 16), loading: busy == 'draft', disabled: busy != null, onPressed: onReopen),
                  ],
                  if (status == 'paid')
                    AppButton(title: 'Notify tutors', variant: ButtonVariant.outline, icon: const Icon(LucideIcons.bellRing, size: 16), loading: busy == 'notify', disabled: busy != null, onPressed: onNotify),
                  if (run != null && run.isDraft)
                    AppButton(title: 'Delete draft', variant: ButtonVariant.ghost, icon: Icon(LucideIcons.trash2, size: 16, color: c.destructive), loading: busy == 'delete', disabled: busy != null, onPressed: onDelete),
                ],
              ),
              if (run == null)
                const AppText(
                  'Classes are counted from attendance registers each tutor marked this month. Set pay rules first (top right).',
                  variant: TextVariant.caption,
                  tone: TextTone.muted,
                ),
            ],
          ),
        ),
        if (run != null && run.warnings.isNotEmpty)
          AppCard(
            borderColor: c.warning.withValues(alpha: 0.5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.xs,
              children: [
                Row(spacing: Spacing.sm, children: [
                  Icon(LucideIcons.triangleAlert, size: 16, color: c.warning),
                  const Expanded(child: AppText('Check before approving', variant: TextVariant.label)),
                ]),
                for (final w in run.warnings.take(6)) AppText('• $w', variant: TextVariant.caption, tone: TextTone.muted),
                if (run.warnings.length > 6) AppText('+${run.warnings.length - 6} more', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          ),
        if (run != null && lines.isEmpty)
          const EmptyState(title: 'No tutors to pay', description: 'No tutor has a pay rule or marked attendance this month.', icon: Icon(LucideIcons.users, size: 26)),
        if (lines.isNotEmpty) SectionHeader(title: 'Tutors', subtitle: 'Tap a tutor for the breakdown, adjustments, payslip and payment'),
      ],
    );

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
        itemCount: lines.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) return header;
          final l = lines[i - 1];
          return Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: ListRow(
              title: l.tutorName,
              subtitle: '${l.classes} ${l.classes == 1 ? 'class' : 'classes'} · ${hoursLabel(l.minutes)}'
                  '${l.adjustmentsTotal != 0 ? ' · adj ${l.adjustmentsTotal > 0 ? '+' : '−'}${formatRupees(l.adjustmentsTotal.abs())}' : ''}',
              left: Icon(LucideIcons.userRound, size: 20, color: c.mutedForeground),
              badge: l.paid ? const AppBadge(label: 'Paid', tone: BadgeTone.success) : null,
              right: AppText(formatRupees(l.net), variant: TextVariant.subheading, tone: l.net < 0 ? TextTone.destructive : TextTone.defaultTone),
              onTap: () => onOpen(l),
            ),
          );
        },
      ),
    );
  }
}

/// One tutor's line: breakdown, adjustments (draft), payslip and payment (approved).
class PayrollLineSheet extends HookConsumerWidget {
  final PayrollRun run;
  final PayrollLineRow line;
  final Future<void> Function() onChanged;
  const PayrollLineSheet({super.key, required this.run, required this.line, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final adjustments = useState(line.adjustments);
    final paid = useState(line.paid);
    final busy = useState(false);
    final kind = useState(AdjustmentKind.bonus);
    final amount = useTextEditingController();
    final reason = useTextEditingController();
    final paidOn = useState(getTodayIST());
    final method = useState('upi');
    final reference = useTextEditingController();
    final amountError = useState<String?>(null);
    final net = line.base + adjustmentsTotal(adjustments.value);
    final editable = run.isDraft;

    Future<void> save(List<PayAdjustment> next, String done) async {
      busy.value = true;
      try {
        await saveAdjustments(line.id, next);
        if (!context.mounted) return;
        adjustments.value = next;
        toast.success(done);
        await onChanged();
      } catch (e) {
        toast.error('Could not save the adjustment', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    Future<void> add() async {
      final paise = parseRupeesToPaise(amount.text);
      if (paise == null || paise <= 0) {
        amountError.value = 'Enter an amount in rupees';
        return;
      }
      if (reason.text.trim().isEmpty) {
        amountError.value = 'Add a short reason (it shows on the payslip)';
        return;
      }
      amountError.value = null;
      await save([...adjustments.value, PayAdjustment(kind.value, paise, reason.text.trim())], '${adjustmentLabels[kind.value]} of ${formatRupees(paise)} added');
      if (context.mounted) {
        amount.clear();
        reason.clear();
      }
    }

    Future<void> pay() async {
      if (busy.value) return;
      final methodLabel = paymentMethods[method.value] ?? method.value;
      if (!await confirm(
        context,
        'Record ${formatRupees(net)} paid to ${line.tutorName} by $methodLabel on ${formatDisplayDate(paidOn.value)}? A salary expense is booked in Finance.',
        title: 'Mark paid',
        confirmLabel: 'Mark paid',
      )) {
        return;
      }
      if (!context.mounted) return;
      final payload = {'line_id': line.id, 'paid_on': paidOn.value, 'method': method.value, 'reference': reference.text.trim(), 'tutor_name': line.tutorName};
      final summary = 'Pay ${line.tutorName} ${formatRupees(net)} (${monthNames[run.month - 1]} ${run.year} salary)';
      if (!await approvalGate(context, ref, type: ApprovalType.payrollPayment, amountPaise: net, summary: summary, payload: payload)) return;
      busy.value = true;
      try {
        await markLinePaid(line.id, paidOn: paidOn.value, method: method.value, reference: reference.text.trim().isEmpty ? null : reference.text.trim());
        if (!context.mounted) return;
        paid.value = true;
        toast.success('${line.tutorName} marked paid', net > 0 ? '${formatRupees(net)} booked as a salary expense.' : 'Nothing to book for a ₹0 salary.');
        await onChanged();
      } catch (e) {
        toast.error('Could not mark paid', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    final current = PayrollLineRow(
      id: line.id,
      runId: line.runId,
      tutorId: line.tutorId,
      tutorName: line.tutorName,
      classes: line.classes,
      minutes: line.minutes,
      students: line.students,
      base: line.base,
      adjustmentsTotal: adjustmentsTotal(adjustments.value),
      net: net,
      adjustments: adjustments.value,
      items: line.items,
      status: paid.value ? 'paid' : line.status,
      paidOn: paid.value && !line.paid ? paidOn.value : line.paidOn,
      method: paid.value && !line.paid ? method.value : line.method,
      reference: paid.value && !line.paid ? reference.text.trim() : line.reference,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppCard(
          color: c.muted,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xs,
            children: [
              const AppText('Net pay', variant: TextVariant.caption, tone: TextTone.muted),
              AppText(formatRupees(net), variant: TextVariant.title, tone: net < 0 ? TextTone.destructive : TextTone.defaultTone),
              AppText('${line.classes} classes · ${hoursLabel(line.minutes)} · gross ${formatRupees(line.base)}', variant: TextVariant.caption, tone: TextTone.muted),
              if (net < 0) const AppText('Deductions exceed the pay. Nothing will be booked for this month.', variant: TextVariant.caption, tone: TextTone.destructive),
            ],
          ),
        ),
        const SectionHeader(title: 'Earnings'),
        if (line.items.isEmpty) const AppText('No earnings: add a pay rule for this tutor, then recalculate.', variant: TextVariant.caption, tone: TextTone.muted),
        for (final i in line.items)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  AppText(i.batchName, variant: TextVariant.label, maxLines: 2),
                  AppText('${payRuleLabels[i.type]} · ${i.qtyLabel} × ${formatRupees(i.rate)}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                ]),
              ),
              AppText(formatRupees(i.amount), variant: TextVariant.label),
            ],
          ),
        const SectionHeader(title: 'Adjustments'),
        if (adjustments.value.isEmpty) const AppText('None', variant: TextVariant.caption, tone: TextTone.muted),
        for (var k = 0; k < adjustments.value.length; k++)
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  AppText(adjustmentLabels[adjustments.value[k].kind]!, variant: TextVariant.label),
                  if (adjustments.value[k].reason.isNotEmpty) AppText(adjustments.value[k].reason, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                ]),
              ),
              AppText('${adjustments.value[k].signed >= 0 ? '+' : '−'}${formatRupees(adjustments.value[k].amount)}',
                  variant: TextVariant.label, tone: adjustments.value[k].signed >= 0 ? TextTone.success : TextTone.destructive),
              if (editable)
                AppIconButton(
                  icon: Icon(LucideIcons.x, size: 18, color: c.mutedForeground),
                  accessibilityLabel: 'Remove adjustment',
                  onPressed: busy.value
                      ? null
                      : () async {
                          final a = adjustments.value[k];
                          if (!await confirm(context, 'Remove the ${adjustmentLabels[a.kind]!.toLowerCase()} of ${formatRupees(a.amount)}?', title: 'Remove adjustment', confirmLabel: 'Remove', destructive: true)) return;
                          await save([...adjustments.value]..removeAt(k), 'Adjustment removed');
                        },
                ),
            ],
          ),
        if (editable)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Segmented<AdjustmentKind>(
                  value: kind.value,
                  scrollable: true,
                  options: const [
                    SegmentOption(value: AdjustmentKind.bonus, label: 'Bonus'),
                    SegmentOption(value: AdjustmentKind.deduction, label: 'Deduction'),
                    SegmentOption(value: AdjustmentKind.advance, label: 'Advance'),
                  ],
                  onChanged: (v) => kind.value = v,
                ),
                AppInput(label: 'Amount (₹)', controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), error: amountError.value),
                AppInput(label: 'Reason', controller: reason, maxLength: 120, hint: kind.value == AdjustmentKind.advance ? 'Advance already paid, recovered from this month' : null),
                AppButton(title: 'Add adjustment', variant: ButtonVariant.secondary, loading: busy.value, onPressed: add),
              ],
            ),
          ),
        AppButton(
          title: 'Payslip PDF',
          variant: ButtonVariant.outline,
          icon: const Icon(LucideIcons.fileText, size: 16),
          onPressed: () => openPayslip(context, PayslipData(tutorName: line.tutorName, month: run.month, year: run.year, runStatus: run.status, line: current)),
        ),
        if (paid.value)
          AppCard(
            color: c.success.withValues(alpha: 0.08),
            child: Row(spacing: Spacing.sm, children: [
              Icon(LucideIcons.circleCheck, size: 18, color: c.success),
              Expanded(
                child: AppText(
                  'Paid${current.paidOn != null ? ' on ${formatDisplayDate(current.paidOn)}' : ''}${current.method != null ? ' · ${paymentMethods[current.method] ?? current.method}' : ''}'
                  '${(current.reference ?? '').isNotEmpty ? ' · Ref ${current.reference}' : ''}',
                  variant: TextVariant.caption,
                ),
              ),
            ]),
          )
        else if (run.status == 'approved') ...[
          const SectionHeader(title: 'Pay this tutor'),
          DateField(label: 'Paid on', value: paidOn.value, maximumDate: DateTime.now(), onChanged: (v) => paidOn.value = v),
          AppSelect<String>(
            label: 'Method',
            value: method.value,
            options: [for (final e in paymentMethods.entries) SelectOption(value: e.key, label: e.value)],
            onChanged: (v) => method.value = v,
          ),
          AppInput(label: 'Reference (UTR / cheque no.)', controller: reference, maxLength: 80),
          AppButton(title: 'Mark paid · ${formatRupees(net < 0 ? 0 : net)}', variant: ButtonVariant.success, fullWidth: true, loading: busy.value, onPressed: pay),
        ] else if (run.isDraft)
          const AppText('Approve the payroll to pay this tutor.', variant: TextVariant.caption, tone: TextTone.muted),
      ],
    );
  }
}
