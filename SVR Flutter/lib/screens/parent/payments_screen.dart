import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../components/payments/payment_confirmation_modal.dart';
import '../../components/payments/receipt_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/payment_status.dart';
import '../../lib/tuition_dues.dart';
import '../../lib/upi_payment.dart';
import '../../models/payment.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/read_only_notice.dart';
import 'components/student_selector.dart';
import 'hooks/use_linked_students.dart';

class _PaymentsData {
  final String key;
  final List<Payment> payments;
  const _PaymentsData(this.key, this.payments);
  // `raw` (not toJson) so legacy statuses like 'confirmed' survive the cache round trip for computeStudentDues.
  Map<String, dynamic> toJson() => {'key': key, 'payments': payments.map((p) => p.raw).toList()};
  factory _PaymentsData.fromJson(Map<String, dynamic> j) =>
      _PaymentsData(j['key'] as String, ((j['payments'] as List?) ?? const []).map((e) => Payment.fromJson((e as Map).cast<String, dynamic>())).toList());
}

// One bounded read per child (about 12 rows a year): the dues maths in lib/lib/tuition_dues.dart needs every row,
// so a separate paged history read would only add a request. Receipts are windowed on the phone below.
Future<_PaymentsData> _loadPayments(String studentId) async {
  final data = await supabase.from('payments').select('*').eq('student_id', studentId).order('created_at', ascending: false);
  return _PaymentsData(studentId, data.map(Payment.fromJson).toList());
}

String _titleOf(Payment p) {
  if (p.description != null && p.description!.isNotEmpty) return p.description!;
  final m = p.month, y = p.year;
  return (m != null && m != 0 && y != null && y != 0) ? 'Fee for ${monthNames[m - 1]} $y' : 'Tuition Fee';
}

String _dmy(String d) => formatDisplayDate(d);

/// RN `PayTarget` has the same shape as the persisted pending-UPI target, so it is reused as-is.
typedef _PayTarget = PendingUpiTarget;

PendingUpiMonth _pm(MonthDueState m) => PendingUpiMonth(month: m.month, year: m.year, amountPaise: m.amountPaise);

_PayTarget _monthTarget(MonthDueState m) => _PayTarget(
      paymentId: m.paymentRecord?['id'] as String?,
      month: m.month,
      year: m.year,
      amountPaise: m.amountPaise,
      label: 'Tuition Fee - ${m.monthName} ${m.year}',
      monthsList: [_pm(m)],
    );

_PayTarget? _totalOutstandingTarget(StudentDuesSummary dues) {
  if (dues.unpaidMonths.isEmpty) return null;
  return _PayTarget(
    amountPaise: dues.totalDuePaise,
    label: 'Total Outstanding (${dues.unpaidMonths.length} Months)',
    monthsList: dues.unpaidMonths.map(_pm).toList(),
    month: dues.oldestUnpaidMonth?.month,
    year: dues.oldestUnpaidMonth?.year,
  );
}

_PayTarget? _backDuesTarget(StudentDuesSummary dues) {
  final pastMonths = dues.unpaidMonths.where((m) => m.status == MonthStatus.overdue).toList();
  if (pastMonths.isEmpty) return null;
  return _PayTarget(
    amountPaise: dues.previousDuesPaise,
    label: 'Past Back Dues (${pastMonths.length} Months)',
    monthsList: pastMonths.map(_pm).toList(),
    month: pastMonths[0].month,
    year: pastMonths[0].year,
  );
}

class ParentPaymentsScreen extends HookConsumerWidget {
  final String? payId;
  const ParentPaymentsScreen({super.key, this.payId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    // Lite phones: hairline borders instead of a blurred shadow under every receipt row.
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final toast = ref.read(toastProvider);
    final ls = useLinkedStudents(ref);
    final sid = ls.selectedId;
    final q = useAsyncData<_PaymentsData>(
      () => _loadPayments(sid!),
      cacheKey: 'parent-payments:${ls.uid}:$sid',
      keys: [sid],
      enabled: sid != null,
      encode: (v) => v.toJson(),
      decode: (j) => _PaymentsData.fromJson((j as Map).cast<String, dynamic>()),
    );
    // Dues drive the header tiles, the Pay button and the month chooser: until THIS child's payments are in,
    // an empty list would read as "N months pending" and offer months that are already paid.
    final loaded = q.data?.key == sid;
    final payments = loaded ? q.data!.payments : const <Payment>[];
    final currentYear = DateTime.now().year;

    final payTarget = useState<_PayTarget?>(null);
    // Reopen a UPI payment interrupted by Android killing the app while the UPI app was in front.
    useEffect(() {
      var active = true;
      getPendingUpi(sid).then((p) {
        if (active && p != null) payTarget.value = p.target;
      });
      return () => active = false;
    }, [sid]);

    Future<void> refresh() async {
      await Future.wait([ls.refresh(), q.refresh()]);
    }

    final selectedStudent = ls.selected;
    final dues = useMemoized(
      () => computeStudentDues(selectedStudent?.createdAt, payments.map((p) => p.raw).toList(), currentYear),
      [selectedStudent?.createdAt, payments, currentYear],
    );

    final completed = useMemoized(() => payments.where((p) => isPaidLikePaymentStatus(p.raw['status'])).toList(), [payments]);
    // Years of receipts: page them.
    final history = useWindowed(completed);

    void initiatePayment(_PayTarget target) => payTarget.value = target;
    void payForMonthState(MonthDueState m) => initiatePayment(_monthTarget(m));
    void payTotalOutstanding() {
      final t = _totalOutstandingTarget(dues);
      if (t != null) initiatePayment(t);
    }

    // Push notification deep-link tap ('/parent/payments?pay=<id>')
    final autoPaid = useRef<String?>(null);
    final ownerLookup = useRef<String?>(null);
    useEffect(() {
      final data = q.data;
      if (payId == null || autoPaid.value == payId || data == null || data.key != sid || q.fromCache) return null;
      Payment? target;
      for (final p in data.payments) {
        if (p.id == payId) target = p;
      }
      if (target == null) {
        // A reminder for the other child: find its owner, switch the shared selection to them and let this
        // effect run again once that child's payments load. Without this the deep link silently did nothing.
        if (ownerLookup.value == payId) return null;
        ownerLookup.value = payId;
        () async {
          try {
            final row = await supabase.from('payments').select('student_id').eq('id', payId!).maybeSingle();
            final owner = row?['student_id'] as String?;
            if (owner != null && owner != sid && ls.students.any((s) => s.id == owner)) ls.select(owner);
          } catch (_) {}
        }();
        return null;
      }
      autoPaid.value = payId;
      if (isPendingPaymentStatus(target.raw['status'])) {
        final now = DateTime.now();
        initiatePayment(_PayTarget(
          paymentId: target.id,
          month: target.month != null && target.month != 0 ? target.month : now.month,
          year: target.year != null && target.year != 0 ? target.year : now.year,
          amountPaise: target.amount,
          label: _titleOf(target),
        ));
      } else {
        toast.success('This fee is already cleared. Thank you!');
      }
      return null;
    }, [payId, q.data, q.fromCache, sid]);

    // The RN modal is declarative (`visible`); here the sheet opens whenever a target is set and clears it on close.
    useEffect(() {
      final t = payTarget.value;
      if (t == null) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;
        await showPaymentConfirmationModal(
          context,
          paymentId: t.paymentId,
          studentId: sid,
          month: t.month,
          year: t.year,
          monthsList: t.monthsList,
          paymentLabel: t.label,
          // A pending record stored with amount 0 leaves the modal with nothing payable and no field to
          // set it ("I've Paid ₹0" always fails), so fall back to the student's monthly fee.
          dueAmountPaise: t.amountPaise > 0 ? t.amountPaise : dues.monthlyFeePaise,
          studentLabel: (selectedStudent?.fullName?.isNotEmpty ?? false) ? selectedStudent!.fullName! : 'Student',
          onSaved: q.refetch,
        );
        if (payTarget.value == t) payTarget.value = null;
      });
      return null;
    }, [payTarget.value]);

    void showReceipt(Payment p) {
      try {
        showReceiptSheet(
          context,
          ReceiptData(
            receiptNumber: 'SVR-${p.id.substring(0, p.id.length < 8 ? p.id.length : 8).toUpperCase()}',
            institutionName: 'SVR Tuition',
            studentName: (selectedStudent?.fullName?.isNotEmpty ?? false) ? selectedStudent!.fullName! : 'Student',
            studentEmail: selectedStudent?.email,
            payerName: 'Parent / Guardian',
            amountPaise: p.amount,
            currency: p.currency,
            paymentStatus: p.raw['status']?.toString() ?? p.status.name,
            paymentMethod: (p.paymentMethod?.isNotEmpty ?? false) ? p.paymentMethod : 'upi',
            transactionId: p.transactionId,
            description: p.description,
            month: p.month,
            year: p.year,
            createdAt: p.createdAt ?? '',
            paidAt: p.paidAt,
          ),
        );
      } catch (_) {
        toast.error('Could not display receipt. Please try again.');
      }
    }

    Future<void> openPayChooser() async {
      final picked = await showAppSheet<_PayTarget>(
        context,
        title: 'Select Tuition Period',
        builder: (ctx) => _PayChooser(dues: dues, isDark: isDark, colors: c, onPick: (t) => Navigator.of(ctx).pop(t)),
      );
      if (picked != null) initiatePayment(picked);
    }

    Widget body() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          // Outstanding Dues Section
          if (dues.totalDuePaise > 0)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.sm),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: Spacing.xs,
                      runSpacing: Spacing.xs,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: Spacing.sm,
                          children: [
                            Icon(LucideIcons.clock, size: 18, color: Palette.red[500]),
                            AppText('Pending Tuition Dues (${formatRupees(dues.totalDuePaise)})', variant: TextVariant.heading, color: Palette.red[600]),
                          ],
                        ),
                        if (dues.unpaidMonths.length > 1)
                          _pill(AppButton(
                            title: 'Pay All (${formatRupees(dues.totalDuePaise)})',
                            size: ButtonSize.sm,
                            onPressed: payTotalOutstanding,
                            icon: const Icon(LucideIcons.wallet, size: 13, color: Palette.white),
                            color: Palette.red[600],
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          )),
                      ],
                    ),
                  ),
                  for (final m in dues.unpaidMonths)
                    () {
                      final isPast = m.status == MonthStatus.overdue;
                      final col = isPast ? Palette.red[500]! : Palette.indigo[500]!;
                      return _Row(
                        color: col.withValues(alpha: isDark ? 0.12 : 0.08),
                        border: col.withValues(alpha: 0.3),
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppText('${m.monthName} ${m.year} Fee', variant: TextVariant.label),
                                _Meta(icon: Icon(LucideIcons.calendar, size: 14, color: c.mutedForeground), child: AppText(isPast ? 'Past Due' : 'Current Month Fee', variant: TextVariant.small, color: isPast ? Palette.red[500] : c.mutedForeground)),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            spacing: 6,
                            children: [
                              AppText(formatRupees(m.amountPaise), variant: TextVariant.heading, color: col),
                              AppButton(
                                title: 'Pay Now',
                                size: ButtonSize.sm,
                                onPressed: () => payForMonthState(m),
                                icon: const Icon(LucideIcons.wallet, size: 14, color: Palette.white),
                                color: isPast ? Palette.red[600] : Palette.indigo[600],
                              ),
                              if (isPast) AppBadge(label: 'Past Due', tone: BadgeTone.destructive, icon: Icon(LucideIcons.triangleAlert, size: 12, color: Palette.red[500])),
                            ],
                          ),
                        ],
                      );
                    }(),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: _Row(
                color: isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : Palette.emerald[50]!,
                border: Palette.emerald[300]!,
                children: [
                  Icon(LucideIcons.circleCheckBig, size: 22, color: Palette.emerald[600]),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText('All Dues Cleared', variant: TextVariant.label, color: Palette.emerald[700], fontWeight: FontWeight.w700),
                        const AppText('Tuition fees are completely paid up to date. You can pay upcoming months in advance.', variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  ),
                  AppButton(title: 'Pay Advance', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: openPayChooser),
                ],
              ),
            ),

          // Payment History
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Icon(LucideIcons.circleCheckBig, size: 18, color: Palette.green[500]),
                    const AppText('Payment History & Receipts', variant: TextVariant.heading),
                  ],
                ),
              ),
              if (completed.isNotEmpty) ...[
                for (final p in history.visible)
                  _Row(
                    key: ValueKey(p.id),
                    color: c.card,
                    border: c.cardBorder,
                    shadow: shadows,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(_titleOf(p), variant: TextVariant.label),
                            if (p.paidAt != null && p.paidAt!.isNotEmpty)
                              _Meta(icon: Icon(LucideIcons.calendar, size: 14, color: c.mutedForeground), child: AppText('Paid on ${_dmy(p.paidAt!)} · ${paymentMethodLabel(p.paymentMethod)}', variant: TextVariant.small, tone: TextTone.muted)),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        spacing: 6,
                        children: [
                          AppBadge(label: 'Fee Cleared ✓', tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheckBig, size: 12, color: Palette.emerald[600])),
                          AppButton(title: 'Receipt', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => showReceipt(p)),
                        ],
                      ),
                    ],
                  ),
                ShowMore(remaining: history.remaining, pageSize: history.pageSize, onTap: history.showMore),
              ] else
                EmptyState(title: 'No past payment records', icon: Icon(LucideIcons.creditCard, size: 26, color: c.mutedForeground)),
            ],
          ),
          const ReadOnlyNotice(text: 'Tuition fees can be paid securely via UPI (GPay, PhonePe, Paytm, or QR) with instant receipt generation.'),
        ],
      );
    }

    final due = dues.totalDuePaise > 0;
    final curStatus = dues.currentMonthState?.status;
    final curPaid = curStatus == MonthStatus.paid;

    return AppScreen(
      refreshing: ls.refreshing || q.refreshing,
      onRefresh: refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: const Color.fromRGBO(245, 158, 11, 0.15), borderRadius: BorderRadius.circular(Radii.md)),
                child: Icon(LucideIcons.creditCard, size: 24, color: Palette.amber[500]),
              ),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('Student Fee Status', variant: TextVariant.title),
                    AppText('Track monthly tuition dues, receipts, and pay anytime', variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
              if (loaded)
                _pill(AppButton(
                  title: due ? 'Pay Fees' : 'Pay Advance',
                  size: ButtonSize.sm,
                  onPressed: openPayChooser,
                  icon: const Icon(LucideIcons.wallet, size: 14, color: Palette.white),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                )),
            ],
          ),

          StudentSelector(students: ls.students, value: ls.selectedId, onChange: ls.select),

          if (ls.loading && ls.students.isEmpty)
            const LoadingState()
          else if (ls.error != null && ls.students.isEmpty)
            ErrorState(error: ls.error, onRetry: ls.refetch)
          else if (sid == null)
            const NoStudentsLinked()
          else if (q.error != null && !loaded)
            ErrorState(error: q.error, onRetry: q.refetch)
          else if (!loaded)
            const SkeletonList(count: 3, lines: 2)
          else ...[
            // flexBasis: '100%' on the first tile → full-width row above the two-up grid.
            StatTile(
              label: 'Tuition Status',
              value: due ? 'Fee Due' : 'All Cleared ✓',
              sub: due ? '${dues.unpaidMonths.length} month(s) pending' : 'Up to date',
              color: due ? Palette.red[500] : Palette.green[500],
              icon: due ? Icon(LucideIcons.triangleAlert, size: 20, color: Palette.red[500]) : Icon(LucideIcons.circleCheckBig, size: 20, color: Palette.green[500]),
            ),
            StatGrid(children: [
              StatTile(
                label: 'Outstanding Due',
                value: due ? formatRupees(dues.totalDuePaise) : '₹0 Due',
                sub: due ? 'Clear previous dues' : 'Zero arrears',
                color: due ? Palette.red[500] : Palette.green[500],
                icon: Icon(LucideIcons.clock, size: 20, color: due ? Palette.red[500] : Palette.green[500]),
              ),
              StatTile(
                label: '${monthNames[DateTime.now().month - 1]} Fee',
                value: curPaid
                    ? 'Paid ✓'
                    : curStatus == MonthStatus.verifying
                        ? 'Review'
                        : formatRupees(dues.currentMonthDuePaise != 0 ? dues.currentMonthDuePaise : dues.monthlyFeePaise),
                sub: curPaid ? 'Paid by ${paymentMethodLabel(dues.currentMonthState?.paymentRecord?['payment_method'])}' : 'Current month fee',
                color: curPaid ? Palette.green[500] : Palette.indigo[500],
                icon: Icon(LucideIcons.calendar, size: 20, color: curPaid ? Palette.green[500] : Palette.indigo[500]),
              ),
            ]),
            body(),
          ],
        ],
      ),
    );
  }
}

/// RN `style={{ borderRadius: radius.full }}` on a Button.
Widget _pill(Widget button) => ClipRRect(borderRadius: BorderRadius.circular(Radii.full), child: button);

/// RN `styles.row`: bordered rounded row, padding md, gap md.
class _Row extends StatelessWidget {
  final Color color, border;
  final bool shadow;
  final List<Widget> children;
  const _Row({super.key, required this.color, required this.border, this.shadow = false, required this.children});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: color, border: Border.all(color: border), borderRadius: BorderRadius.circular(Radii.lg), boxShadow: shadow ? Shadows.card : null),
          child: Row(spacing: Spacing.md, children: children),
        ),
      );
}

/// RN `styles.meta`: icon + text line under a row title.
class _Meta extends StatelessWidget {
  final Widget icon, child;
  const _Meta({required this.icon, required this.child});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(spacing: 6, children: [icon, Flexible(child: child)]),
      );
}

/// "Select Tuition Period" sheet body: pops with the chosen [_PayTarget].
class _PayChooser extends StatelessWidget {
  final StudentDuesSummary dues;
  final bool isDark;
  final ThemeColors colors;
  final ValueChanged<_PayTarget> onPick;
  const _PayChooser({required this.dues, required this.isDark, required this.colors, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final pastCount = dues.unpaidMonths.where((m) => m.status == MonthStatus.overdue).length;
    final current = dues.currentMonthState;
    final oldest = dues.oldestUnpaidMonth;
    final next = dues.nextMonthState;
    void payTotalOutstanding() {
      final t = _totalOutstandingTarget(dues);
      if (t != null) onPick(t);
    }

    void payBackDues() {
      final t = _backDuesTarget(dues);
      if (t != null) onPick(t);
    }

    Widget option({required Color border, required Color bg, required VoidCallback onTap, required Widget left, required Widget right}) => Tap(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(Radii.lg)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: Spacing.md,
              children: [Expanded(child: left), right],
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // Option 1: Total Outstanding Dues (Bulk)
        if (dues.unpaidMonths.length > 1)
          option(
            onTap: payTotalOutstanding,
            border: isDark ? const Color.fromRGBO(244, 63, 94, 0.5) : const Color(0xfff43f5e),
            bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : const Color(0xfffff1f2),
            left: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                AppBadge(label: 'All Outstanding (${dues.unpaidMonths.length} Months)', tone: BadgeTone.destructive),
                const Padding(padding: EdgeInsets.only(top: 2), child: AppText('Clear Total Balance', variant: TextVariant.heading, fontWeight: FontWeight.w800)),
              ],
            ),
            right: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 6,
              children: [
                AppText(formatRupees(dues.totalDuePaise), variant: TextVariant.heading, color: Palette.red[600], fontWeight: FontWeight.w800),
                _pill(AppButton(
                  title: 'Pay All',
                  size: ButtonSize.sm,
                  onPressed: payTotalOutstanding,
                  icon: const Icon(LucideIcons.wallet, size: 13, color: Palette.white),
                  color: Palette.red[600],
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                )),
              ],
            ),
          ),

        // Option 2: Past Back Dues Only
        if (dues.previousDuesPaise > 0 && dues.previousDuesPaise != dues.totalDuePaise)
          option(
            onTap: payBackDues,
            border: isDark ? const Color.fromRGBO(245, 158, 11, 0.5) : const Color(0xfffde68a),
            bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : const Color(0xfffffbeb),
            left: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                AppBadge(label: 'Back Dues ($pastCount Months)', tone: BadgeTone.warning),
                const Padding(padding: EdgeInsets.only(top: 2), child: AppText('Past Arrears Only', variant: TextVariant.heading, fontWeight: FontWeight.w800)),
              ],
            ),
            right: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 6,
              children: [
                AppText(formatRupees(dues.previousDuesPaise), variant: TextVariant.heading, color: Palette.amber[600], fontWeight: FontWeight.w800),
                _pill(AppButton(
                  title: 'Pay Back Dues',
                  size: ButtonSize.sm,
                  onPressed: payBackDues,
                  icon: const Icon(LucideIcons.wallet, size: 13, color: Palette.white),
                  color: Palette.amber[600],
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                )),
              ],
            ),
          ),

        // Option 3: Current Month
        if (current != null && current.status == MonthStatus.due)
          option(
            onTap: () => onPick(_monthTarget(current)),
            border: Palette.indigo[400]!,
            bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : Palette.indigo[50]!,
            left: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppBadge(label: 'Current Month', tone: BadgeTone.neutral),
                Padding(padding: const EdgeInsets.only(top: 4), child: AppText('${current.monthName} ${current.year}', variant: TextVariant.heading, fontWeight: FontWeight.w800)),
              ],
            ),
            right: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 4,
              children: [
                AppText(formatRupees(current.amountPaise), variant: TextVariant.heading, color: Palette.indigo[600], fontWeight: FontWeight.w800),
                AppButton(title: 'Pay This Mo', size: ButtonSize.sm, onPressed: () => onPick(_monthTarget(current))),
              ],
            ),
          ),

        // Option 4: Oldest Unpaid Single Month
        if (oldest != null && !identical(oldest, current) && dues.unpaidMonths.length > 1)
          option(
            onTap: () => onPick(_monthTarget(oldest)),
            border: colors.border,
            bg: colors.card,
            left: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppBadge(label: 'Oldest Single Month', tone: BadgeTone.destructive),
                Padding(padding: const EdgeInsets.only(top: 4), child: AppText('${oldest.monthName} ${oldest.year}', variant: TextVariant.heading, fontWeight: FontWeight.w800)),
              ],
            ),
            right: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 4,
              children: [
                AppText(formatRupees(oldest.amountPaise), variant: TextVariant.heading, fontWeight: FontWeight.w800),
                AppButton(title: 'Pay 1 Month', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => onPick(_monthTarget(oldest))),
              ],
            ),
          ),

        // Option 5: Next Month Advance
        if (next != null && next.status != MonthStatus.paid && next.status != MonthStatus.verifying)
          option(
            onTap: () => onPick(_monthTarget(next)),
            border: colors.border,
            bg: colors.card,
            left: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppBadge(label: 'Advance Payment', tone: BadgeTone.neutral),
                Padding(padding: const EdgeInsets.only(top: 4), child: AppText('${next.monthName} ${next.year}', variant: TextVariant.heading, fontWeight: FontWeight.w800)),
              ],
            ),
            right: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 4,
              children: [
                AppText(formatRupees(next.amountPaise), variant: TextVariant.heading, fontWeight: FontWeight.w800),
                AppButton(title: 'Pay Advance', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => onPick(_monthTarget(next))),
              ],
            ),
          ),
      ],
    );
  }
}
