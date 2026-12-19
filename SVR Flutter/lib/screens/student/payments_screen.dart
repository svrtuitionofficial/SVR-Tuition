/// Port of RN `screens/student/PaymentsScreen.tsx` (route `/student/payments?pay=<id>`, header "Fee Status").
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/payments/fee_data.dart';
import '../../components/payments/fee_due_cards.dart';
import '../../components/payments/payment_confirmation_modal.dart';
import '../../components/payments/receipt_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/receipt.dart' show receiptNumberFor;
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/fee_engine.dart' show feeScheduleFromRaw;
import '../../lib/payment_status.dart';
import '../../lib/tuition_dues.dart';
import '../../lib/upi_payment.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'account_notice.dart';
import 'payments/fee_tracker_card.dart';
import 'payments/pay_chooser_sheet.dart';

class StudentPaymentsData {
  final List<PaymentJson> payments;
  final Map<String, dynamic>? studentInfo;

  /// Fee plans / overrides / rules rows (`loadFeeConfig`); null until fee automation is set up.
  final Map<String, dynamic>? feeConfig;
  const StudentPaymentsData({required this.payments, required this.studentInfo, this.feeConfig});

  Map<String, dynamic> toJson() => {'payments': payments, 'studentInfo': studentInfo, 'feeConfig': feeConfig};
  factory StudentPaymentsData.fromJson(Object? j) {
    final m = (j as Map).cast<String, dynamic>();
    return StudentPaymentsData(
      payments: ((m['payments'] as List?) ?? const []).map((p) => (p as Map).cast<String, dynamic>()).toList(),
      studentInfo: m['studentInfo'] is Map ? (m['studentInfo'] as Map).cast<String, dynamic>() : null,
      feeConfig: m['feeConfig'] is Map ? (m['feeConfig'] as Map).cast<String, dynamic>() : null,
    );
  }
}

Future<StudentPaymentsData> loadStudentPayments(String uid, {Map<String, dynamic>? studentInfo}) async {
  final feeConfig = loadFeeConfig(uid); // in parallel; never throws
  final studentFuture = studentInfo != null
      ? Future<Map<String, dynamic>?>.value(studentInfo)
      : supabase.from('profiles').select('id, full_name, created_at').eq('id', uid).maybeSingle().catchError((_) => null);
  final paymentsFuture = supabase.from('payments').select('*').eq('student_id', uid).order('created_at', ascending: false).catchError((_) => <Map<String, dynamic>>[]);

  final results = await Future.wait([studentFuture, paymentsFuture, feeConfig]);
  final payments = (results[1] as List).cast<Map<String, dynamic>>();
  return StudentPaymentsData(
    payments: payments,
    studentInfo: results[0] as Map<String, dynamic>?,
    feeConfig: results[2] as Map<String, dynamic>?,
  );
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
    final profile = ref.watch(profileProvider);
    final uid = profile?.id ?? '';
    final cachedProfile = useMemoized(() => {
      'id': profile?.id,
      'full_name': profile?.fullName,
      'created_at': profile?.createdAt,
    }, [profile?.id, profile?.fullName, profile?.createdAt]);

    final d = useAsyncData<StudentPaymentsData>(
      () => uid.isEmpty ? Completer<StudentPaymentsData>().future : loadStudentPayments(uid, studentInfo: cachedProfile),
      cacheKey: uid.isEmpty ? null : 'student-payments:$uid',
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
    final schedule = useMemoized(() => feeScheduleFromRaw(data?.feeConfig), [data?.feeConfig]);
    final dues = useMemoized(() => computeStudentDues(createdAt, payments, currentYear, schedule: schedule), [createdAt, payments, currentYear, schedule]);
    // The 12-month grid and the history list are the only things the year pill drives.
    final yearDues = useMemoized(() {
      final y = int.tryParse(yearFilter.value) ?? currentYear;
      return y == currentYear ? dues : computeStudentDues(createdAt, payments, y, schedule: schedule);
    }, [dues, createdAt, payments, yearFilter.value, currentYear, schedule]);
    final filteredHistory = useMemoized(() => payments.where((p) => '${p['year']}' == yearFilter.value).toList(), [payments, yearFilter.value]);
    final studentLabel = _str(data?.studentInfo?['full_name']) ?? _str(profile?.fullName) ?? 'Student';

    // Open direct payment modal
    Future<void> initiatePayment(PendingUpiTarget target, {String? detail}) async {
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
          detail: detail,
          allowPartial: schedule?.rules.installmentsAllowed ?? false,
        );
      } finally {
        modalOpen.value = false;
      }
    }

    void payForMonthState(MonthDueState m) => initiatePayment(
          PendingUpiTarget(
            paymentId: _str(m.paymentRecord?['id']),
            month: m.month,
            year: m.year,
            amountPaise: m.amountPaise,
            label: 'Tuition Fee - ${m.monthName} ${m.year}',
            monthsList: [PendingUpiMonth(month: m.month, year: m.year, amountPaise: m.amountPaise)],
          ),
          detail: dueDetail([m]),
        );

    void payTotalOutstanding() {
      if (dues.unpaidMonths.isEmpty) return;
      initiatePayment(PendingUpiTarget(
        amountPaise: dues.totalDuePaise,
        label: 'Total Outstanding (${dues.unpaidMonths.length} Months)',
        monthsList: [for (final m in dues.unpaidMonths) PendingUpiMonth(month: m.month, year: m.year, amountPaise: m.amountPaise)],
        month: dues.oldestUnpaidMonth?.month,
        year: dues.oldestUnpaidMonth?.year,
      ), detail: dueDetail(dues.unpaidMonths));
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
      ), detail: dueDetail(pastMonths));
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!active) return;
        getPendingUpi(uid).then((p) {
          if (active && p != null) initiatePayment(p.target);
        });
      });
      return () => active = false;
    }, [uid]);

    // Push notification deep-link tap ('/student/payments?pay=<id>')
    useEffect(() {
      final id = payId;
      if (id == null || id.isEmpty || autoPaid.value == id || data == null || d.fromCache) return null;
      autoPaid.value = id;
      // Monthly due reminder: '/student/payments?pay=2026-10'.
      final ym = RegExp(r'^(\d{4})-(\d{2})').firstMatch(id);
      if (ym != null) {
        final y = int.parse(ym[1]!), m = int.parse(ym[2]!);
        final sched = y == currentYear ? dues : computeStudentDues(createdAt, data.payments, y, schedule: schedule);
        final state = m >= 1 && m <= 12 ? sched.months[m - 1] : null;
        if (state == null) return null;
        if (state.canPay && state.amountPaise > 0) {
          payForMonthState(state);
        } else if (state.status == MonthStatus.verifying) {
          toast.info('Payment received', 'It is being verified against the bank statement.');
        } else {
          toast.success('This fee is already cleared. Thank you!');
        }
        return null;
      }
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
          receiptNumber: receiptNumberFor(id: id, referenceId: _str(p['reference_id'])),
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

    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Widget heroBanner() {
      final hasDue = dues.totalDuePaise > 0;
      final count = dues.unpaidMonths.length;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.lg),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? const [Color(0xff090d16), Color(0xff0f172a)]
                : const [Color(0xff0f172a), Color(0xff1e293b)],
          ),
          borderRadius: BorderRadius.circular(Radii.xl),
          border: Border.all(
            color: isDark ? const Color(0xff1e293b) : const Color(0xff334155),
            width: 1,
          ),
          boxShadow: shadows
              ? [
                  BoxShadow(
                    color: const Color(0xff0f172a).withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: hasDue
                        ? const Color(0xff2d1519)
                        : const Color(0xff062319),
                    borderRadius: BorderRadius.circular(Radii.full),
                    border: Border.all(
                      color: hasDue
                          ? const Color(0xff4c1d24)
                          : const Color(0xff064e3b),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasDue)
                        Container(
                          width: 6.5,
                          height: 6.5,
                          decoration: const BoxDecoration(
                            color: Color(0xfff43f5e),
                            shape: BoxShape.circle,
                          ),
                        )
                      else
                        const Icon(LucideIcons.circleCheck, size: 12, color: Color(0xff34d399)),
                      const SizedBox(width: 6),
                      Text(
                        hasDue
                            ? '$count ${count == 1 ? 'Month' : 'Months'} Pending'
                            : 'All Fees Cleared',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 11.5,
                          letterSpacing: 0.2,
                          color: hasDue ? const Color(0xfffda4af) : const Color(0xff6ee7b7),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(LucideIcons.graduationCap, size: 12, color: Color(0xff94a3b8)),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            studentLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: Color(0xffcbd5e1),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasDue ? 'TOTAL OUTSTANDING' : 'CURRENT BALANCE',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                          color: Color(0xff94a3b8),
                        ),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          hasDue ? formatRupees(dues.totalDuePaise) : '₹0',
                          style: const TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.8,
                            color: Color(0xfff8fafc),
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                AppButton(
                  borderRadius: BorderRadius.circular(Radii.full),
                  title: hasDue ? 'Pay Fees' : 'Pay Advance',
                  size: ButtonSize.sm,
                  variant: hasDue ? ButtonVariant.primary : ButtonVariant.outline,
                  onPressed: openChooser,
                  icon: Icon(
                    hasDue ? LucideIcons.arrowRight : LucideIcons.wallet,
                    size: 14,
                    color: Colors.white,
                  ),
                  color: hasDue ? const Color(0xffe11d48) : null,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                ),
              ],
            ),
            if (hasDue && dues.oldestUnpaidMonth != null) ...[
              const SizedBox(height: Spacing.md),
              Container(
                padding: const EdgeInsets.only(top: Spacing.sm),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xff1e293b), width: 1)),
                ),
                child: Row(
                  children: [
                    const Icon(LucideIcons.calendarClock, size: 12, color: Color(0xff64748b)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Oldest due from ${dues.oldestUnpaidMonth!.monthName} ${dues.oldestUnpaidMonth!.year} · Monthly fee ${formatRupees(dues.monthlyFeePaise)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xff94a3b8),
                          fontWeight: FontWeight.w400,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    void showHistorySheet() {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: c.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl)),
        ),
        builder: (ctx) {
          final isDarkTheme = Theme.of(ctx).brightness == Brightness.dark;
          return SafeArea(
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
              ),
              padding: const EdgeInsets.all(Spacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const AppText('Payment Records', variant: TextVariant.subheading, fontWeight: FontWeight.w800),
                      AppBadge(label: '${filteredHistory.length} records'),
                    ],
                  ),
                  const SizedBox(height: Spacing.xs),
                  Text(
                    'Archived payment transactions and receipts for ${yearFilter.value}',
                    style: TextStyle(fontSize: 12, color: c.mutedForeground),
                  ),
                  const SizedBox(height: Spacing.md),
                  if (filteredHistory.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
                      child: EmptyState(
                        title: 'No payment records for ${yearFilter.value}',
                        icon: Icon(LucideIcons.history, size: 26, color: c.mutedForeground),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: filteredHistory.length,
                        separatorBuilder: (_, _) => Divider(height: 1, color: c.border.withValues(alpha: 0.6)),
                        itemBuilder: (_, i) {
                          final p = filteredHistory[i];
                          return InkWell(
                            onTap: isPaidLikePaymentStatus(p['status'])
                                ? () {
                                    Navigator.of(ctx).pop();
                                    showReceipt(p);
                                  }
                                : null,
                            borderRadius: BorderRadius.circular(Radii.md),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                              child: Row(
                                spacing: Spacing.md,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        AppText(paymentLabelOf(p), variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 2),
                                        AppText(_historyDate(p['created_at']), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                        if (!isPaidLikePaymentStatus(p['status']))
                                          Padding(
                                            padding: const EdgeInsets.only(top: 4),
                                            child: AppBadge(
                                              label: formatPaymentStatusLabel(p['status']),
                                              tone: _statusTone[normalizePaymentStatus(p['status']) ?? 'unknown'] ?? BadgeTone.neutral,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (isPaidLikePaymentStatus(p['status']))
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AppText(
                                          formatRupees(_int(p['amount'])),
                                          variant: TextVariant.body,
                                          fontWeight: FontWeight.w700,
                                          color: isDarkTheme ? Palette.emerald[300] : Palette.emerald[700],
                                        ),
                                        const SizedBox(height: 2),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(LucideIcons.circleCheck, size: 11, color: Palette.emerald[600]),
                                            const SizedBox(width: 3),
                                            AppText(
                                              'Cleared',
                                              variant: TextVariant.caption,
                                              fontWeight: FontWeight.w600,
                                              color: Palette.emerald[600],
                                              fontSize: 11,
                                            ),
                                          ],
                                        ),
                                      ],
                                    )
                                  else
                                    AppButton(
                                      borderRadius: BorderRadius.circular(Radii.full),
                                      title: 'Pay',
                                      size: ButtonSize.sm,
                                      onPressed: () {
                                        Navigator.of(ctx).pop();
                                        payPending(p);
                                      },
                                      color: Palette.amber[600],
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    return Scaffold(
      appBar: stackAppBar(
        context,
        ref,
        'Fee Status',
        actions: [
          PopupMenuButton<String>(
            icon: Icon(LucideIcons.ellipsisVertical, size: 20, color: c.mutedForeground),
            tooltip: 'Options',
            color: c.card,
            elevation: 4,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md), side: BorderSide(color: c.border, width: hairline)),
            onSelected: (val) {
              if (val == 'history') showHistorySheet();
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'history',
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Icon(LucideIcons.history, size: 16, color: c.foreground),
                    AppText('Payment Records', variant: TextVariant.body, color: c.foreground),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: AppScreen(
        onRefresh: d.refresh,
        refreshing: d.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            // Say why chat/downloads are locked; the Pay buttons below are the way out.
            ?accountNotice(paymentRestriction(profile)),
            if (d.staleFallback) CachedDataBanner(onRetry: d.refresh),

            if (d.loading && data == null)
              const SkeletonPayments()
            else if (d.error != null && data == null)
              ErrorState(error: d.error, onRetry: d.refetch)
            else ...[
              // Outstanding Balance Hero Card
              RepaintBoundary(child: heroBanner()),

              // One card per unpaid month (breakdown + one-tap UPI), and "pay all dues" in one payment.
              if (dues.unpaidMonths.isNotEmpty)
                RepaintBoundary(
                  child: FeeDueCards(
                    dues: dues,
                    onPayMonth: payForMonthState,
                    onPayAll: payTotalOutstanding,
                    rulesText: schedule?.rules.describe(),
                  ),
                ),

              // 12-Month Interactive Grid with Integrated Year Switcher
              RepaintBoundary(
                child: FeeTrackerCard(
                  dues: yearDues,
                  yearFilter: yearFilter.value,
                  onYearChanged: (y) => yearFilter.value = y,
                  onShowReceipt: showReceipt,
                  onPayMonth: payForMonthState,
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
  return dt == null ? 'Invalid Date' : DateFormat('d MMM y').format(dt);
}
