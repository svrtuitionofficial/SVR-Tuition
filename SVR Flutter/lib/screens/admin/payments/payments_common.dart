/// Shared helpers for the admin Payments screen (port of the module-level helpers in `PaymentsScreen.tsx`).
library;

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestList, PostgrestTransformBuilder;

import '../../../lib/date_utils.dart' show monthNames;
import '../../../lib/tuition_dues.dart';
import '../../../models/payment.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

/// Payment columns the admin payment views read (web `ADMIN_PAYMENT_COLUMNS`: payments.* minus Stripe / overdue-job bookkeeping).
const adminPaymentColumns =
    'id, student_id, amount, currency, payment_method, transaction_id, status, description, month, year, due_date, paid_at, waived_by, waived_at, waived_reason, paid_by, reference_id, verified_by, verified_at, notes, proof_url, created_at';

/// PostgREST caps a response at 1000 rows: page with range() so a growing centre is never silently truncated.
/// [query] must be ordered by a unique key (e.g. `.order('id')`) so pages do not overlap.
Future<List<Map<String, dynamic>>> fetchAllRows(PostgrestTransformBuilder<PostgrestList> Function() query, {int page = 1000}) async {
  final out = <Map<String, dynamic>>[];
  for (var from = 0; ; from += page) {
    final rows = await query().range(from, from + page - 1);
    out.addAll(rows);
    if (rows.length < page) return out;
  }
}

// `isMissingSchema` (table / column / RPC not deployed yet) now comes from ui/setup_needed.dart via ui.dart: the copy
// that lived here made every file importing both ambiguous.

bool nz(String? s) => s != null && s.isNotEmpty;

/// `s.father_phone || s.mother_phone || s.phone`
String? familyPhone(Profile s) => nz(s.fatherPhone)
    ? s.fatherPhone
    : nz(s.motherPhone)
    ? s.motherPhone
    : nz(s.phone)
    ? s.phone
    : null;

/// `s.full_name || s.email`
String studentLabel(Profile s) => nz(s.fullName) ? s.fullName! : s.email;

/// The DB status string as stored (legacy `confirmed` / `rejected` included); the enum on [Payment] folds those into `pending`.
String rawStatus(Payment p) => (p.raw['status'] as String?) ?? p.status.name;

String decodeHtml(String? s) => (s ?? '')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#x27;', "'")
    .replaceAll('&#x2F;', '/')
    .replaceAll('&#x60;', '`')
    .replaceAll('&#x3D;', '=');

const presetAmounts = [500, 1000, 1500, 2000, 2500, 3000];

const statusTone = <String, BadgeTone>{'paid': BadgeTone.success, 'pending': BadgeTone.warning, 'failed': BadgeTone.destructive};

/// What a sheet changed, so the screen re-reads just those rows instead of the whole ledger.
typedef PaymentChange = ({List<String> upserted, List<String> deleted});

/// "September" for 9; null for a missing / out-of-range month (old rows, bad imports) instead of a RangeError.
String? monthNameOf(int? month) => month != null && month >= 1 && month <= 12 ? monthNames[month - 1] : null;

/// "September 2026" / "2026" / "this term" for a payment's fee period.
String feePeriodLabel(int? month, int? year) {
  final m = monthNameOf(month);
  if (m != null && year != null) return '$m $year';
  return year != null ? '$year' : (m ?? 'this term');
}

/// Dues for the previous AND current calendar year, so November / December arrears do not vanish on 1 January.
/// [payments] are raw rows, newest first (the fee is the latest non-zero paid amount, as in `computeStudentDues`).
StudentDuesSummary computeDuesAcrossYears(String? createdAt, List<PaymentJson> payments, int currentYear) {
  final prev = computeStudentDues(createdAt, payments, currentYear - 1);
  final cur = computeStudentDues(createdAt, payments, currentYear);
  final unpaid = [...prev.unpaidMonths, ...cur.unpaidMonths];
  return StudentDuesSummary(
    months: [...prev.months, ...cur.months],
    monthlyFeePaise: cur.monthlyFeePaise,
    totalPaidPaise: cur.totalPaidPaise,
    thisYearPaidPaise: cur.thisYearPaidPaise,
    previousDuesPaise: prev.totalDuePaise + cur.previousDuesPaise,
    currentMonthDuePaise: cur.currentMonthDuePaise,
    totalDuePaise: prev.totalDuePaise + cur.totalDuePaise,
    oldestUnpaidMonth: unpaid.firstOrNull,
    currentMonthState: cur.currentMonthState,
    nextMonthState: cur.nextMonthState,
    unpaidMonths: unpaid,
    advanceMonths: cur.advanceMonths,
    availableYears: cur.availableYears,
  );
}

/// A UPI id the apps can pay into: `name@handle` (letters, digits, . _ -), no spaces.
bool isValidUpiId(String v) => RegExp(r'^[a-zA-Z0-9._-]{2,256}@[a-zA-Z][a-zA-Z0-9.-]{1,63}$').hasMatch(v.trim());

class StudentDuesItem {
  final Profile student;
  final List<Payment> payments;
  final StudentDuesSummary dues;
  const StudentDuesItem({required this.student, required this.payments, required this.dues});
}

/// Sheet body with a sticky footer (RN `Sheet footer=`): scrollable form on top, action row pinned below.
/// Use with `showAppSheet(scroll: false, ...)`. `busy` blocks back/barrier dismissal while a save is in flight.
class SheetForm extends StatelessWidget {
  final List<Widget> children;
  final Widget footer;
  final double spacing;
  final bool busy;
  const SheetForm({super.key, required this.children, required this.footer, this.spacing = Spacing.md, this.busy = false});

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: spacing, children: children),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: footer,
        ),
      ],
    ),
  );
}

/// Bordered info box (RN `styles.summary`).
class SummaryBox extends StatelessWidget {
  final Color color;
  final Color borderColor;
  final List<Widget> children;
  const SummaryBox({super.key, required this.color, required this.borderColor, required this.children});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(Spacing.md),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(Radii.md),
      border: Border.all(color: borderColor),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: children),
  );
}

/// Selectable pill (RN `styles.presetChip` via `Tap`).
class PresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color surface;
  final Color border;
  final Color foreground;
  final FontWeight? weight;
  const PresetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.surface,
    required this.border,
    required this.foreground,
    this.weight,
  });

  @override
  Widget build(BuildContext context) {
    final blue = Palette.blue[600]!;
    return Tap(
      onTap: onTap,
      scale: 0.94,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? blue.withValues(alpha: 0.094) : surface,
          borderRadius: BorderRadius.circular(Radii.full),
          border: Border.all(color: selected ? blue : border),
        ),
        child: AppText(label, variant: TextVariant.caption, fontWeight: weight ?? FontWeight.w600, color: selected ? blue : foreground),
      ),
    );
  }
}
