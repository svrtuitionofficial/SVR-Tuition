import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/date_utils.dart' show formatRupees, monthNames;
import '../../../lib/payment_status.dart';
import '../../../lib/tuition_dues.dart';
import '../../../models/payment.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

/// One student in the "Student Dues Ledger" card.
class LedgerRow extends ConsumerWidget {
  final StudentDuesItem item;
  final bool isLast;
  final void Function(String studentId, int? month, int? year, int? amountPaise) onRecord;
  final void Function(Payment payment, String studentName) onReviewProof;
  final VoidCallback onSetStartMonth;
  final VoidCallback onRemind;
  const LedgerRow({
    super.key,
    required this.item,
    required this.isLast,
    required this.onRecord,
    required this.onReviewProof,
    required this.onSetStartMonth,
    required this.onRemind,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final s = item.student;
    final dues = item.dues;
    final hasDues = dues.totalDuePaise > 0;
    final pendingVerification = item.payments.where((p) => isPendingPaymentStatus(rawStatus(p)) && (nz(p.proofUrl) || nz(p.transactionId))).firstOrNull;
    final joined = DateTime.tryParse(s.createdAt ?? '')?.toLocal();
    final now = DateTime.now();

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: Spacing.md),
        decoration: isLast
            ? null
            : BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)),
                ),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.xs,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                Avatar(name: studentLabel(s), size: 40),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(studentLabel(s), variant: TextVariant.label, fontWeight: FontWeight.w800, maxLines: 1),
                      AppText(
                        '${familyPhone(s) ?? s.email}${joined != null ? ' • Joined ${DateFormat('MMM y').format(joined)}' : ''}',
                        variant: TextVariant.caption,
                        tone: TextTone.muted,
                        maxLines: 2,
                      ),
                    ],
                  ),
                ),
                // Badges scale down on 320 dp / large text rather than pushing the name off-screen.
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 2,
                    children: [
                      if (pendingVerification != null)
                        const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: AppBadge(label: 'Needs Verification', tone: BadgeTone.warning),
                        ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: AppBadge(
                          label: hasDues ? '${formatRupees(dues.totalDuePaise)} Due' : 'Cleared ✓',
                          tone: hasDues ? BadgeTone.destructive : BadgeTone.success,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (dues.unpaidMonths.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.xs,
                  children: [
                    const AppText('Unpaid Months (tap chip to record payment):', variant: TextVariant.caption, tone: TextTone.muted),
                    Wrap(
                      spacing: Spacing.xs,
                      runSpacing: Spacing.xs,
                      children: [
                        for (final m in dues.unpaidMonths)
                          () {
                            final overdue = m.status == MonthStatus.overdue;
                            return Tap(
                              key: ValueKey('${m.year}-${m.month}'),
                              onTap: () => onRecord(s.id, m.month, m.year, m.amountPaise),
                              scale: 0.94,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: overdue
                                      ? (isDark ? const Color.fromRGBO(239, 68, 68, 0.2) : Palette.red[50])
                                      : (isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50]),
                                  borderRadius: BorderRadius.circular(Radii.sm),
                                  border: Border.all(color: overdue ? Palette.red[500]! : Palette.indigo[400]!),
                                ),
                                child: AppText(
                                  '${m.shortMonthName} ${m.year}: ${formatRupees(m.amountPaise)}',
                                  variant: TextVariant.caption,
                                  fontWeight: FontWeight.w700,
                                  color: overdue ? Palette.red[700] : Palette.indigo[700],
                                ),
                              ),
                            );
                          }(),
                      ],
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AppText(
                  '✓ All tuition fees paid up to date through ${monthNames[now.month - 1]}',
                  variant: TextVariant.caption,
                  color: Palette.emerald[600],
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: [
                  if (pendingVerification != null)
                    AppButton(
                      title: 'Review Proof',
                      size: ButtonSize.sm,
                      onPressed: () => onReviewProof(pendingVerification, nz(s.fullName) ? s.fullName! : (s.email.isNotEmpty ? s.email : 'Student')),
                      icon: const Icon(LucideIcons.image, size: 14, color: Palette.white),
                      color: Palette.amber[600],
                    ),
                  AppButton(
                    title: 'Record Payment',
                    size: ButtonSize.sm,
                    onPressed: () => onRecord(s.id, dues.oldestUnpaidMonth?.month, dues.oldestUnpaidMonth?.year, dues.oldestUnpaidMonth?.amountPaise),
                    icon: const Icon(LucideIcons.plus, size: 14, color: Palette.white),
                  ),
                  AppButton(
                    title: 'Set Start Month',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: onSetStartMonth,
                    icon: Icon(LucideIcons.calendar, size: 14, color: c.foreground),
                  ),
                  if (hasDues && familyPhone(s) != null)
                    AppButton(
                      title: 'Remind (WhatsApp)',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: onRemind,
                      icon: Icon(LucideIcons.messageCircle, size: 14, color: Palette.green[600]),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
