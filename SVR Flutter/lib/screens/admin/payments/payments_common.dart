/// Shared helpers for the admin Payments screen (port of the module-level helpers in `PaymentsScreen.tsx`).
library;

import 'package:flutter/material.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../lib/tuition_dues.dart';
import '../../../models/payment.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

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

/// Payment columns the admin payment views use (payments.* minus the Stripe / overdue-job bookkeeping columns).
const adminPaymentColumns =
    'id, student_id, amount, currency, payment_method, transaction_id, status, description, month, year, due_date, paid_at, waived_by, waived_at, waived_reason, paid_by, reference_id, verified_by, verified_at, notes, proof_url, created_at';

/// Approve ('paid') or reject ('failed') a submitted payment through the API (event log + notifications).
/// Only an unreachable network falls back to a direct write: a 400/403/429 means the write was rejected, and
/// writing straight to Supabase would skip event logging and tell the admin nothing.
Future<void> setPaymentVerification(Payment p, String newStatus) async {
  try {
    await api<dynamic>('/api/payments/record', method: 'PATCH', body: {'paymentId': p.id, 'status': newStatus});
  } catch (apiErr) {
    if (!isNetworkError(apiErr)) rethrow;
    final adminUid = supabase.auth.currentUser?.id;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final update = <String, dynamic>{'status': newStatus, 'updated_at': nowIso};
    if (newStatus == 'paid') {
      update['verified_by'] = adminUid;
      update['verified_at'] = nowIso;
      if (!nz(p.paidAt)) update['paid_at'] = nowIso;
    }
    await supabase.from('payments').update(update).eq('id', p.id);
  }
}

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
  const PresetChip({super.key, required this.label, required this.selected, required this.onTap, required this.surface, required this.border, required this.foreground, this.weight});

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
