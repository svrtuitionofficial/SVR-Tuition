/// Port of RN `screens/student/PaymentsScreen.tsx` (route `/student/payments?pay=<id>`, header "Fee Status").
library;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../components/payments/payment_confirmation_modal.dart';
import '../../components/payments/receipt_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/payment_status.dart';
import '../../lib/tuition_dues.dart';
import '../../lib/upi_payment.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'account_notice.dart';
import 'payments/fee_tracker_card.dart';
import 'payments/pay_chooser_sheet.dart';

final _fmtDay = DateFormat('d MMM y');

class StudentPaymentsData {
  final List<PaymentJson> payments;
  final Map<String, dynamic>? studentInfo;
  const StudentPaymentsData({required this.payments, required this.studentInfo});

  Map<String, dynamic> toJson() => {'payments': payments, 'studentInfo': studentInfo};
  factory StudentPaymentsData.fromJson(Object? j) {
    final m = (j as Map).cast<String, dynamic>();
    return StudentPaymentsData(
      payments: ((m['payments'] as List?) ?? const []).map((p) => (p as Map).cast<String, dynamic>()).toList(),
      studentInfo: m['studentInfo'] is Map ? (m['studentInfo'] as Map).cast<String, dynamic>() : null,
    );
  }
}

Future<StudentPaymentsData> loadStudentPayments(String uid) async {
  // Both reads in parallel (was two sequential round trips on every open). Future.wait rethrows the original
  // error, so an offline failure still reaches the cache fallback as a network error.
  final student = supabase.from('profiles').select('id, full_name, created_at').eq('id', uid).maybeSingle().then<Map<String, dynamic>?>((r) => r, onError: (Object e) {
    if (e is PostgrestException) return null;
    throw e;
  });
  final payments = supabase.from('payments').select('*').eq('student_id', uid).order('created_at', ascending: false).then((r) => r, onError: (Object e) {
    if (e is PostgrestException) throw Exception('Failed to load payments');
    throw e;
  });
  final r = await Future.wait<Object?>([student, payments]);
  return StudentPaymentsData(payments: r[1] as List<Map<String, dynamic>>, studentInfo: r[0] as Map<String, dynamic>?);
}

int? _int(Object? v) => v is num ? v.toInt() : null;
String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
bool _hasMonthYear(PaymentJson p) => (_int(p['month']) ?? 0) != 0 && (_int(p['year']) ?? 0) != 0;

String paymentLabelOf(PaymentJson p) => _hasMonthYear(p) ? '${monthNames[_int(p['month'])! - 1]} ${p['year']}' : _str(p['description']) ?? 'Tuition Fee';

String paymentNoteOf(PaymentJson p) => _hasMonthYear(p)
    ? 'Fee payment - ${monthNames[_int(p['month'])! - 1]} ${p['year']}'
    : _str(p['description']) != null
        ? 'Fee payment - ${p['description']}'
        : 'Fee payment - Tuition Fee';

const _statusTone = {'paid': BadgeTone.success, 'pending': BadgeTone.warning, 'failed': BadgeTone.destructive, 'refunded': BadgeTone.neutral};

class StudentPaymentsScreen extends HookConsumerWidget {
  final String? payId;
  const StudentPaymentsScreen({super.key, this.payId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final layout = useLayout();
    final profile = ref.watch(profileProvider);
    final uid = profile!.id;

    final d = useAsyncData<StudentPaymentsData>(
      () => loadStudentPayments(uid),
      cacheKey: 'student-payments:$uid',
      keys: [uid],
      decode: StudentPaymentsData.fromJson,
      encode: (v) => v.toJson(),
    );
    final data = d.data;
    final autoPaid = useRef<String?>(null);
    final modalOpen = useRef(false);
    final currentYear = DateTime.now().year;
    final yearFilter = useState(currentYear.toString());

    final payments = data?.payments ?? const <PaymentJson>[];
    final createdAt = _str(data?.studentInfo?['created_at']);
    // `dues` is always the current year: the hero balance, the three tiles and the pay chooser talk about
    // "this month", so tapping a previous-year pill must not repoint them at last year's months.
    final dues = useMemoized(() => computeStudentDues(createdAt, payments, currentYear), [createdAt, payments, currentYear]);
    // The 12-month grid and the history list are the only things the year pill drives.
    final yearDues = useMemoized(() {
      final y = int.tryParse(yearFilter.value) ?? currentYear;
      return y == currentYear ? dues : computeStudentDues(createdAt, payments, y);
    }, [dues, createdAt, payments, yearFilter.value, currentYear]);
    final filteredHistory = useMemoized(() => payments.where((p) => '${p['year']}' == yearFilter.value).toList(), [payments, yearFilter.value]);
    // A year holds twelve months plus the odd extra fee, but nothing caps it: mount a page of rows at a time.
    final history = useWindowed(filteredHistory);
    final studentLabel = _str(data?.studentInfo?['full_name']) ?? _str(profile.fullName) ?? 'Student';

    // Open direct payment modal
    Future<void> initiatePayment(PendingUpiTarget target) async {
      if (modalOpen.value || !context.mounted) return;
      modalOpen.value = true;
      // A pending record stored with amount 0 leaves the modal with nothing payable and no field to set it.
      final amountPaise = target.amountPaise > 0 ? target.amountPaise : dues.monthlyFeePaise;
      try {
        await showPaymentConfirmationModal(
          context,
          paymentId: target.paymentId,
          studentId: uid,
          month: target.month,
          year: target.year,
          monthsList: target.monthsList,
          paymentLabel: target.label.isNotEmpty ? target.label : 'Tuition Fee',
          dueAmountPaise: amountPaise,
          studentLabel: studentLabel,
          onSaved: d.refetch,
        );
      } finally {
        modalOpen.value = false;
      }
    }

    void payForMonthState(MonthDueState m) => initiatePayment(PendingUpiTarget(
          paymentId: _str(m.paymentRecord?['id']),
          month: m.month,
          year: m.year,
          amountPaise: m.amountPaise,
          label: 'Tuition Fee - ${m.monthName} ${m.year}',
          monthsList: [PendingUpiMonth(month: m.month, year: m.year, amountPaise: m.amountPaise)],
        ));

    void payTotalOutstanding() {
      if (dues.unpaidMonths.isEmpty) return;
      initiatePayment(PendingUpiTarget(
        amountPaise: dues.totalDuePaise,
        label: 'Total Outstanding (${dues.unpaidMonths.length} Months)',
        monthsList: [for (final m in dues.unpaidMonths) PendingUpiMonth(month: m.month, year: m.year, amountPaise: m.amountPaise)],
        month: dues.oldestUnpaidMonth?.month,
        year: dues.oldestUnpaidMonth?.year,
      ));
    }

    void payBackDues() {
      final pastMonths = dues.unpaidMonths.where((m) => m.status == MonthStatus.overdue).toList();
      if (pastMonths.isEmpty) return;
      initiatePayment(PendingUpiTarget(
        amountPaise: dues.previousDuesPaise,
        label: 'Past Back Dues (${pastMonths.length} Months)',
        monthsList: [for (final m in pastMonths) PendingUpiMonth(month: m.month, year: m.year, amountPaise: m.amountPaise)],
        month: pastMonths.first.month,
        year: pastMonths.first.year,
      ));
    }

    void payPending(PaymentJson p) {
      final now = DateTime.now();
      initiatePayment(PendingUpiTarget(
        paymentId: _str(p['id']),
        month: (_int(p['month']) ?? 0) != 0 ? _int(p['month']) : now.month,
        year: (_int(p['year']) ?? 0) != 0 ? _int(p['year']) : now.year,
        amountPaise: _int(p['amount']) ?? 0,
        label: paymentLabelOf(p),
      ));
    }

    // Reopen a UPI payment interrupted by Android killing the app while the UPI app was in front.
    useEffect(() {
      var active = true;
      getPendingUpi(uid).then((p) {
        if (active && p != null) initiatePayment(p.target);
      });
      return () => active = false;
    }, [uid]);

    // Push notification deep-link tap ('/student/payments?pay=<id>')
    useEffect(() {
      final id = payId;
      if (id == null || id.isEmpty || autoPaid.value == id || data == null || d.fromCache) return null;
      autoPaid.value = id;
      final target = data.payments.where((p) => p['id'] == id).firstOrNull;
      if (target != null && isPendingPaymentStatus(target['status'])) {
        payPending(target);
      } else if (target != null) {
        toast.success('This fee is already cleared. Thank you!');
      }
      return null;
    }, [payId, data, d.fromCache]);

    void showReceipt(PaymentJson p) {
      final id = _str(p['id']) ?? '';
      showReceiptSheet(
        context,
        ReceiptData(
          receiptNumber: 'SVR-${(id.length > 8 ? id.substring(0, 8) : id).toUpperCase()}',
          institutionName: 'SVR Tuition',
          studentName: studentLabel,
          amountPaise: _int(p['amount']) ?? 0,
          currency: _str(p['currency']),
          paymentStatus: '${p['status'] ?? ''}',
          paymentMethod: _str(p['payment_method']) ?? 'upi',
          transactionId: _str(p['transaction_id']) ?? _str(p['stripe_payment_id']),
          description: _str(p['description']),
          month: _int(p['month']),
          year: _int(p['year']),
          createdAt: _str(p['created_at']) ?? '',
          paidAt: _str(p['paid_at']),
        ),
      );
    }

    void openChooser() => showPayChooserSheet(
          context,
          dues: dues,
          onPayTotalOutstanding: payTotalOutstanding,
          onPayBackDues: payBackDues,
          onPayMonth: payForMonthState,
        );

    Widget tile({required String label, required Widget iconCircle, required String value, required Color valueColor, required String sub, VoidCallback? onTap}) {
      final box = Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: c.cardBorder), boxShadow: shadows ? Shadows.card : null),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [Flexible(child: AppText(label, variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11, fontWeight: FontWeight.w600, maxLines: 1)), iconCircle],
            ),
            Padding(padding: const EdgeInsets.only(top: 2), child: AppText(value, variant: TextVariant.subheading, color: valueColor, fontWeight: FontWeight.w800, fontSize: 16, maxLines: 1)),
            AppText(sub, variant: TextVariant.caption, tone: TextTone.muted, fontSize: 10, maxLines: 2),
          ],
        ),
      );
      return onTap == null ? box : Tap(onTap: onTap, child: box);
    }

    // Three-up unless the phone is too narrow to hold a rupee amount per tile.
    Widget tileRow(List<Widget> tiles) => layout.isSmall
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: tiles)
        : Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.sm, children: [for (final t in tiles) Expanded(child: t)]);

    Widget iconCircle(Color bg, Widget icon) => Container(width: 24, height: 24, decoration: BoxDecoration(color: bg, shape: BoxShape.circle), child: Center(child: icon));

    final currentState = dues.currentMonthState;
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Widget heroBanner() {
      final hasDue = dues.totalDuePaise > 0;
      return Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(
          color: hasDue ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.08) : const Color(0xfffff1f2)) : (isDark ? const Color.fromRGBO(16, 185, 129, 0.08) : const Color(0xfff0fdf4)),
          borderRadius: BorderRadius.circular(Radii.xl),
          border: Border.all(color: hasDue ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.3) : const Color(0xfffecdd3)) : (isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!)),
          boxShadow: shadows ? Shadows.card : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.xs,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: hasDue ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.2) : const Color(0xffffe4e6)) : (isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100]),
                borderRadius: BorderRadius.circular(Radii.full),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  if (hasDue) Container(width: 6, height: 6, decoration: BoxDecoration(color: Palette.rose[600], shape: BoxShape.circle)) else Icon(LucideIcons.circleCheck, size: 13, color: Palette.emerald[600]),
                  Flexible(
                    child: Text(
                      hasDue ? '${dues.unpaidMonths.length} ${dues.unpaidMonths.length == 1 ? 'Month' : 'Months'} Pending' : 'All Fees Cleared',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                        letterSpacing: 0.3,
                        color: hasDue ? (isDark ? const Color(0xfffda4af) : Palette.rose[700]) : (isDark ? Palette.emerald[300] : Palette.emerald[700]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(hasDue ? 'TOTAL OUTSTANDING' : 'BALANCE DUE', variant: TextVariant.caption, tone: TextTone.muted, fontWeight: FontWeight.w700, fontSize: 10, maxLines: 1, style: const TextStyle(letterSpacing: 0.8)),
                        // Money never truncates: shrink the figure to the space left beside the button.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            hasDue ? formatRupees(dues.totalDuePaise) : '₹0',
                            maxLines: 1,
                            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5, color: hasDue ? (isDark ? const Color(0xfffda4af) : Palette.rose[700]) : (isDark ? Palette.emerald[300] : Palette.emerald[700])),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasDue)
                    AppButton(
                      borderRadius: BorderRadius.circular(Radii.full),
                      title: 'Pay Fees',
                      size: ButtonSize.sm,
                      onPressed: openChooser,
                      icon: const Icon(LucideIcons.arrowRight, size: 14, color: Palette.white),
                      color: Palette.rose[600],
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    )
                  else
                    AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay Advance', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: openChooser, padding: const EdgeInsets.symmetric(horizontal: 16)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Fee Status'),
      body: AppScreen(
        onRefresh: d.refresh,
        refreshing: d.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            // Say why chat/downloads are locked; the Pay buttons below are the way out.
            ?accountNotice(paymentRestriction(profile)),

            // Sleek Top Header (button drops below the title on narrow phones / large text)
            Reveal(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Spacing.md,
                runSpacing: Spacing.sm,
                children: [
                  const AppText('Fee Status', variant: TextVariant.title, fontWeight: FontWeight.w800, fontSize: 22),
                  if (dues.totalDuePaise > 0)
                    AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay Fees', size: ButtonSize.sm, onPressed: openChooser, icon: const Icon(LucideIcons.creditCard, size: 14, color: Palette.white), padding: const EdgeInsets.symmetric(horizontal: 14))
                  else
                    AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay Advance', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: openChooser, icon: Icon(LucideIcons.wallet, size: 14, color: c.foreground), padding: const EdgeInsets.symmetric(horizontal: 14)),
                ],
              ),
            ),

            if (d.loading && data == null)
              const SkeletonPayments()
            else if (d.error != null && data == null)
              ErrorState(error: d.error, onRetry: d.refetch)
            else ...[
              // Outstanding Balance Hero Card
              Reveal(delay: 40, child: heroBanner()),

              // Quick 3-Stat Overview (Clear, Distinct, No Repetition)
              Reveal(
                delay: 80,
                child: tileRow([
                    tile(
                      label: 'Back Dues',
                      iconCircle: iconCircle(isDark ? const Color.fromRGBO(244, 63, 94, 0.15) : const Color(0xffffe4e6), Icon(LucideIcons.rotateCcwClock, size: 12, color: Palette.rose[600])),
                      value: formatRupees(dues.previousDuesPaise),
                      valueColor: dues.previousDuesPaise > 0 ? Palette.rose[600]! : Palette.emerald[600]!,
                      sub: 'Past months',
                      onTap: () => dues.previousDuesPaise > 0 ? payBackDues() : toast.info('No past back dues pending.'),
                    ),
                    tile(
                      label: '${monthNames[DateTime.now().month - 1].substring(0, 3)} Fee',
                      iconCircle: iconCircle(isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : const Color(0xffe0e7ff), Icon(LucideIcons.calendar, size: 12, color: Palette.indigo[600])),
                      value: currentState?.status == MonthStatus.paid
                          ? 'Paid ✓'
                          : currentState?.status == MonthStatus.verifying
                              ? 'Review'
                              : formatRupees(dues.currentMonthDuePaise != 0 ? dues.currentMonthDuePaise : dues.monthlyFeePaise),
                      valueColor: currentState?.status == MonthStatus.paid ? Palette.emerald[600]! : Palette.indigo[600]!,
                      sub: 'Current month',
                      onTap: () {
                        if (currentState != null && currentState.canPay) {
                          payForMonthState(currentState);
                        } else if (currentState?.status == MonthStatus.paid) {
                          toast.info('Current month fee is already paid.');
                        } else if (currentState?.status == MonthStatus.verifying) {
                          toast.info('Payment submitted and currently awaiting verification.');
                        }
                      },
                    ),
                    tile(
                      label: 'Monthly Fee',
                      iconCircle: iconCircle(isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!, Icon(LucideIcons.wallet, size: 12, color: c.mutedForeground)),
                      value: formatRupees(dues.monthlyFeePaise),
                      valueColor: c.foreground,
                      sub: 'Tuition rate',
                    ),
                ]),
              ),

              // 12-Month Interactive Grid with Integrated Year Switcher
              Reveal(
                delay: 120,
                child: FeeTrackerCard(
                  dues: yearDues,
                  yearFilter: yearFilter.value,
                  onYearChanged: (y) => yearFilter.value = y,
                  onShowReceipt: showReceipt,
                  onPayMonth: payForMonthState,
                ),
              ),

              // Payment History
              Reveal(
                delay: 160,
                child: AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CardHeader(title: 'Payment History & Receipts', right: AppBadge(label: '${filteredHistory.length} records')),
                      if (filteredHistory.isEmpty)
                        EmptyState(title: 'No payment records for ${yearFilter.value}', icon: Icon(LucideIcons.receipt, size: 26, color: c.mutedForeground))
                      else
                        for (final (i, p) in history.visible.indexed)
                          Container(
                            key: ValueKey(p['id']),
                            padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                            decoration: i < history.visible.length - 1 ? BoxDecoration(border: Border(bottom: BorderSide(width: hairline, color: c.border))) : null,
                            child: Row(
                              spacing: Spacing.md,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText(paymentLabelOf(p), variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 2),
                                      AppText(_historyDate(p['created_at']), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Wrap(
                                          spacing: Spacing.sm,
                                          runSpacing: Spacing.xs,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            if (isPaidLikePaymentStatus(p['status']))
                                              AppBadge(label: 'Fee Cleared ✓', tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheck, size: 12, color: Palette.emerald[600]))
                                            else ...[
                                              AppText(formatRupees(_int(p['amount'])), variant: TextVariant.subheading, fontWeight: FontWeight.w800, color: Palette.rose[600]),
                                              AppBadge(label: formatPaymentStatusLabel(p['status']), tone: _statusTone[normalizePaymentStatus(p['status']) ?? 'unknown'] ?? BadgeTone.neutral),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isPaidLikePaymentStatus(p['status']))
                                  AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Receipt', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => showReceipt(p), icon: Icon(LucideIcons.receipt, size: 14, color: c.foreground))
                                else
                                  AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay', size: ButtonSize.sm, onPressed: () => payPending(p), color: Palette.amber[600]),
                              ],
                            ),
                          ),
                      ShowMore(remaining: history.remaining, pageSize: history.pageSize, onTap: history.showMore),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// `new Date(p.created_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })`
String _historyDate(Object? v) {
  final dt = v is String ? DateTime.tryParse(v)?.toLocal() : null;
  return dt == null ? 'Invalid Date' : _fmtDay.format(dt);
}
