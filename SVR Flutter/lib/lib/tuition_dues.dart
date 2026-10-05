import 'package:collection/collection.dart';

import 'date_utils.dart';
import 'fee_engine.dart';
import 'payment_status.dart';

/// Payment rows are raw `payments` JSON maps (snake_case keys) until `models/payment.dart` lands.
typedef PaymentJson = Map<String, dynamic>;

enum MonthStatus {
  notEnrolled, // Month before student joined (no fee required, no symbol)
  exempt, // Month explicitly exempted / waived by admin (no symbol, ₹0 due)
  paid, // Fee has been paid and verified
  verifying, // Payment submitted (UTR/screenshot), awaiting admin approval
  overdue, // Past active month with unpaid dues
  due, // Current calendar month, unpaid
  upcoming, // Future calendar month, available for advance payment
}

class MonthDueState {
  final int month; // 1-12
  final int year;
  final String monthName;
  final String shortMonthName;
  final MonthStatus status;
  final int amountPaise;
  final PaymentJson? paymentRecord;
  final bool canPay;
  final String label;

  /// Line-by-line price (plan, discount, late fee, already paid) when fee plans / rules are configured.
  final FeeBreakdown? breakdown;
  const MonthDueState({
    required this.month,
    required this.year,
    required this.monthName,
    required this.shortMonthName,
    required this.status,
    required this.amountPaise,
    required this.paymentRecord,
    required this.canPay,
    required this.label,
    this.breakdown,
  });
}

class StudentDuesSummary {
  final List<MonthDueState> months;
  final int monthlyFeePaise;
  final int totalPaidPaise;
  final int thisYearPaidPaise;
  final int previousDuesPaise;
  final int currentMonthDuePaise;
  final int totalDuePaise;
  final MonthDueState? oldestUnpaidMonth;
  final MonthDueState? currentMonthState;
  final MonthDueState? nextMonthState;
  final List<MonthDueState> unpaidMonths;
  final List<MonthDueState> advanceMonths;
  final List<int> availableYears;
  const StudentDuesSummary({
    required this.months,
    required this.monthlyFeePaise,
    required this.totalPaidPaise,
    required this.thisYearPaidPaise,
    required this.previousDuesPaise,
    required this.currentMonthDuePaise,
    required this.totalDuePaise,
    required this.oldestUnpaidMonth,
    required this.currentMonthState,
    required this.nextMonthState,
    required this.unpaidMonths,
    required this.advanceMonths,
    required this.availableYears,
  });
}

const _defaultMonthlyFeePaise = 100000; // ₹1,000

int _amount(PaymentJson p) => (p['amount'] as num?)?.toInt() ?? 0;
int? _int(Object? v) => v is num ? v.toInt() : null;
bool _truthy(Object? v) => v != null && v != '' && v != false && v != 0;

bool isExemptPaymentRecord(PaymentJson? p) {
  if (p == null) return false;
  if (_truthy(p['waived_at']) || _truthy(p['waived_by'])) return true;
  final desc = (p['description'] as String? ?? '').toLowerCase();
  final notes = (p['notes'] as String? ?? '').toLowerCase();
  if (desc.contains('waiv') || desc.contains('exempt') || notes.contains('waiv') || notes.contains('exempt')) return true;
  if (isPaidLikePaymentStatus(p['status']) && _amount(p) == 0) return true;
  return false;
}

/// Computes a student's real tuition dues schedule for a given year.
/// Handles:
/// - Past dues (months enrolled in the past without a payment)
/// - Current month due
/// - Advance payments for upcoming months
/// - Pre-admission months (not enrolled)
/// - Admin waived / exempted months (exempt)
/// - With a [schedule] (fee plans / overrides / rules): per-month price, discounts, late fees after the due day + grace,
///   and part payments (a month is paid once the paid rows reach its net fee). Months without a plan or override keep
///   the legacy rule (fee = latest paid amount, any paid row settles the month) plus the late fee.
StudentDuesSummary computeStudentDues(
  String? studentCreatedAt,
  List<PaymentJson> payments,
  int targetYear, {
  int? customFeePaise,
  ({int month, int year})? feeStart,
  FeeSchedule? schedule,
  DateTime? now,
}) {
  now ??= DateTime.now();
  final currentYear = now.year;
  final currentMonth = now.month; // 1-based

  // 1. Determine monthly tuition fee:
  // Use customFeePaise if provided, or find the most recent paid payment amount, or default to ₹1,000.
  final paidPayments = payments.where((p) => isPaidLikePaymentStatus(p['status']) && !isExemptPaymentRecord(p)).toList();
  final lastPaidRecord = paidPayments.isNotEmpty ? paidPayments[0] : null;
  final legacyFeePaise = customFeePaise ?? (lastPaidRecord != null && _amount(lastPaidRecord) != 0 ? _amount(lastPaidRecord) : _defaultMonthlyFeePaise);
  final currentFee = schedule?.feeFor(currentYear, currentMonth, fallbackPaise: legacyFeePaise);
  final monthlyFeePaise = currentFee != null && currentFee.basePaise > 0 ? currentFee.netPaise : legacyFeePaise;

  // 2. Parse join date / fee start
  var joinYear = targetYear;
  var joinMonth = 1;
  if (feeStart != null && feeStart.year != 0 && feeStart.month != 0) {
    joinYear = feeStart.year;
    joinMonth = feeStart.month;
  } else if (studentCreatedAt != null && studentCreatedAt.isNotEmpty) {
    final d = DateTime.tryParse(studentCreatedAt)?.toLocal();
    if (d != null) {
      joinYear = d.year;
      joinMonth = d.month;
    }
  }

  // 3. Available years for dropdown
  final paymentYears = payments.map((p) => _int(p['year'])).whereType<int>().where((y) => y > 2000);
  final availableYears = {currentYear, currentYear - 1, joinYear, ...paymentYears}.toList()..sort((a, b) => b - a);

  // 4. Build monthly states
  final months = <MonthDueState>[];
  for (var m = 1; m <= 12; m++) {
    final monthName = monthNames[m - 1];
    final shortMonthName = monthName.substring(0, 3).toUpperCase();
    final records = payments.where((p) => _int(p['year']) == targetYear && _int(p['month']) == m).toList();
    final exemptRecord = records.where(isExemptPaymentRecord).firstOrNull;
    final paidRecord = records.where((p) => isPaidLikePaymentStatus(p['status']) && !isExemptPaymentRecord(p)).firstOrNull;
    final pendingRecord = records.where((p) => isPendingPaymentStatus(p['status']) && !isExemptPaymentRecord(p)).firstOrNull;

    var status = MonthStatus.upcoming;
    PaymentJson? paymentRecord;
    var amountPaise = monthlyFeePaise;
    var canPay = true;
    var label = '$monthName $targetYear';
    FeeBreakdown? breakdown;

    final isBeforeJoin = targetYear < joinYear || (targetYear == joinYear && m < joinMonth);
    final isPastMonth = targetYear < currentYear || (targetYear == currentYear && m < currentMonth);
    final isCurrentMonth = targetYear == currentYear && m == currentMonth;
    final isFutureMonth = targetYear > currentYear || (targetYear == currentYear && m > currentMonth);

    final priced = schedule?.feeFor(targetYear, m, fallbackPaise: legacyFeePaise);
    if (priced != null && exemptRecord == null && !priced.fallbackBase) {
      // Plan / override priced month: part payments count, the late fee is added on top of what is left.
      final paidSum = records.where((p) => isPaidLikePaymentStatus(p['status']) && !isExemptPaymentRecord(p)).fold<int>(0, (s, p) => s + _amount(p));
      final verifying = records.where((p) => isPendingPaymentStatus(p['status']) && !isExemptPaymentRecord(p) && (_truthy(p['proof_url']) || _truthy(p['transaction_id']))).toList();
      final pendingSum = verifying.fold<int>(0, (s, p) => s + _amount(p));
      final free = schedule!.overrideFor(ymOf(targetYear, m))?.customFeePaise == 0 || priced.basePaise > 0;
      if (priced.netPaise == 0 && paidSum == 0) {
        status = free ? MonthStatus.exempt : MonthStatus.notEnrolled;
        amountPaise = 0;
        canPay = false;
        label = free ? '$monthName (No Fee)' : '$monthName (Not Enrolled)';
      } else if (paidSum > 0 && paidSum >= priced.netPaise) {
        status = MonthStatus.paid;
        paymentRecord = paidRecord;
        amountPaise = paidSum;
        canPay = false;
        label = '$monthName (Paid)';
      } else if (verifying.isNotEmpty && paidSum + pendingSum >= priced.netPaise) {
        status = MonthStatus.verifying;
        paymentRecord = verifying.first;
        amountPaise = pendingSum;
        canPay = false;
        label = '$monthName (Verifying)';
      } else if (isBeforeJoin && paidSum + pendingSum == 0) {
        status = MonthStatus.notEnrolled;
        amountPaise = 0;
        canPay = false;
        label = '$monthName (Not Enrolled)';
      } else {
        final late = isFutureMonth ? 0 : schedule.lateFeeFor(targetYear, m, priced.netPaise, now);
        breakdown = priced.copyWith(lateFeePaise: late, alreadyPaidPaise: paidSum + pendingSum);
        amountPaise = breakdown.totalPaise;
        canPay = true;
        paymentRecord = pendingRecord;
        final part = paidSum + pendingSum > 0;
        if (isPastMonth) {
          status = MonthStatus.overdue;
          label = part ? '$monthName (Balance Due)' : '$monthName (Past Due)';
        } else if (isCurrentMonth) {
          status = MonthStatus.due;
          label = part ? '$monthName (Balance Due)' : '$monthName (This Month)';
        } else {
          status = MonthStatus.upcoming;
          label = '$monthName (Advance)';
        }
      }
    } else if (exemptRecord != null) {
      status = MonthStatus.exempt;
      paymentRecord = exemptRecord;
      amountPaise = 0;
      canPay = false;
      label = '$monthName (Exempt)';
    } else if (paidRecord != null) {
      status = MonthStatus.paid;
      paymentRecord = paidRecord;
      amountPaise = _amount(paidRecord);
      canPay = false;
      label = '$monthName (Paid)';
    } else if (pendingRecord != null && (_truthy(pendingRecord['proof_url']) || _truthy(pendingRecord['transaction_id']))) {
      status = MonthStatus.verifying;
      paymentRecord = pendingRecord;
      amountPaise = _amount(pendingRecord) != 0 ? _amount(pendingRecord) : monthlyFeePaise;
      canPay = false;
      label = '$monthName (Verifying)';
    } else if (isBeforeJoin) {
      status = MonthStatus.notEnrolled;
      amountPaise = 0;
      canPay = false;
      label = '$monthName (Not Enrolled)';
    } else if (isPastMonth) {
      status = MonthStatus.overdue;
      canPay = true;
      label = '$monthName (Past Due)';
      paymentRecord = pendingRecord;
    } else if (isCurrentMonth) {
      status = MonthStatus.due;
      canPay = true;
      label = '$monthName (This Month)';
      paymentRecord = pendingRecord;
    } else if (isFutureMonth) {
      status = MonthStatus.upcoming;
      canPay = true;
      label = '$monthName (Advance)';
      paymentRecord = pendingRecord;
    }

    if (schedule != null && breakdown == null && (status == MonthStatus.overdue || status == MonthStatus.due)) {
      final base = priced ?? FeeBreakdown(basePaise: legacyFeePaise, fallbackBase: true);
      final late = schedule.lateFeeFor(targetYear, m, base.netPaise, now);
      breakdown = base.copyWith(lateFeePaise: late);
      amountPaise = breakdown.totalPaise;
    }

    months.add(MonthDueState(
      month: m,
      year: targetYear,
      monthName: monthName,
      shortMonthName: shortMonthName,
      status: status,
      amountPaise: amountPaise,
      paymentRecord: paymentRecord,
      canPay: canPay,
      label: label,
      breakdown: breakdown,
    ));
  }

  // 5. Compute aggregates
  final totalPaidPaise = paidPayments.fold<int>(0, (s, p) => s + _amount(p));
  final thisYearPaidPaise = paidPayments.where((p) => _int(p['year']) == targetYear).fold<int>(0, (s, p) => s + _amount(p));

  // Unpaid months (overdue past months + current month)
  final unpaidMonths = months.where((m) => m.status == MonthStatus.overdue || m.status == MonthStatus.due).toList();
  final previousDuesPaise = months.where((m) => m.status == MonthStatus.overdue).fold<int>(0, (s, m) => s + m.amountPaise);
  final currentMonthState = months.where((m) => m.year == currentYear && m.month == currentMonth).firstOrNull;
  final currentMonthDuePaise = currentMonthState != null && (currentMonthState.status == MonthStatus.due || currentMonthState.status == MonthStatus.overdue)
      ? currentMonthState.amountPaise
      : 0;

  final totalDuePaise = previousDuesPaise + (currentMonthState?.status == MonthStatus.due ? currentMonthDuePaise : 0);

  // Oldest unpaid month for sequential due clearance
  final oldestUnpaidMonth = unpaidMonths.isNotEmpty ? unpaidMonths[0] : null;

  // Next month for advance payment
  final nextMonthNum = currentMonth == 12 ? 1 : currentMonth + 1;
  final nextYearNum = currentMonth == 12 ? currentYear + 1 : currentYear;
  final nextMonthState = months.where((m) => m.year == nextYearNum && m.month == nextMonthNum).firstOrNull;

  final advanceMonths = months.where((m) => m.status == MonthStatus.upcoming).toList();

  return StudentDuesSummary(
    months: months,
    monthlyFeePaise: monthlyFeePaise,
    totalPaidPaise: totalPaidPaise,
    thisYearPaidPaise: thisYearPaidPaise,
    previousDuesPaise: previousDuesPaise,
    currentMonthDuePaise: currentMonthDuePaise,
    totalDuePaise: totalDuePaise,
    oldestUnpaidMonth: oldestUnpaidMonth,
    currentMonthState: currentMonthState,
    nextMonthState: nextMonthState,
    unpaidMonths: unpaidMonths,
    advanceMonths: advanceMonths,
    availableYears: availableYears,
  );
}
