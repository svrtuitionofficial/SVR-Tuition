import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/date_utils.dart' show formatRupees;
import '../../../lib/payment_status.dart';
import '../../../lib/whatsapp.dart' show toWhatsAppNumber;
import '../../../models/payment.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

/// One payment in the "Payment Records" card.
class RecordRow extends ConsumerWidget {
  final Payment payment;
  final Profile? student;
  final bool isLast;
  final String? verifyingId;
  final VoidCallback onEdit;
  final VoidCallback onPreview;
  final VoidCallback onReceipt;
  final void Function(String newStatus) onVerify;
  final VoidCallback onWhatsApp;
  const RecordRow({
    super.key,
    required this.payment,
    required this.student,
    required this.isLast,
    required this.verifyingId,
    required this.onEdit,
    required this.onPreview,
    required this.onReceipt,
    required this.onVerify,
    required this.onWhatsApp,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final p = payment;
    final s = student;
    final raw = rawStatus(p);
    final status = normalizePaymentStatus(raw) ?? '';
    final isPaid = isPaidLikePaymentStatus(raw);
    final manualUnverified = nz(p.paidBy) && p.paidBy != p.studentId && !nz(p.verifiedBy) && !nz(p.waivedAt);
    final unverified = manualUnverified || (status == 'pending' && (nz(p.proofUrl) || nz(p.transactionId)));
    final busy = verifyingId != null;
    final mine = verifyingId == p.id;
    final chipIcon = isDark ? Palette.slate[200]! : Palette.slate[700]!;
    final created = DateTime.tryParse(p.createdAt ?? '')?.toLocal();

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
          spacing: 6,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: Spacing.sm,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(
                        s != null && nz(s.fullName) ? s.fullName! : 'Unknown Student',
                        variant: TextVariant.subheading,
                        fontWeight: FontWeight.w700,
                        maxLines: 1,
                      ),
                      AppText(s != null && s.email.isNotEmpty ? s.email : 'No email', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                    ],
                  ),
                ),
                AppIconButton(
                  label: 'Edit payment record',
                  size: 38,
                  onPressed: onEdit,
                  icon: Icon(LucideIcons.pencil, size: 15, color: c.foreground),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: Spacing.sm,
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AppText(formatRupees(p.amount), variant: TextVariant.heading, color: isPaid ? Palette.green[600] : c.foreground, maxLines: 1),
                  ),
                ),
                AppBadge(label: formatPaymentStatusLabel(raw), tone: statusTone[status] ?? BadgeTone.neutral),
              ],
            ),
            AppText(
              'Period: ${feePeriodLabel(p.month, p.year)} · Created: ${created != null ? DateFormat('d MMM y').format(created) : '—'}',
              variant: TextVariant.small,
              tone: TextTone.muted,
            ),
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  if (nz(p.description))
                    AppText(decodeHtml(p.description), variant: TextVariant.small)
                  else
                    const AppText(
                      'No description',
                      variant: TextVariant.small,
                      tone: TextTone.muted,
                      style: TextStyle(fontStyle: FontStyle.italic),
                    ),
                  Wrap(
                    spacing: Spacing.xs,
                    runSpacing: Spacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AppBadge(
                        label: paymentMethodLabel(p.paymentMethod),
                        icon: Icon(LucideIcons.receipt, size: 12, color: chipIcon),
                      ),
                      if (nz(p.transactionId))
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 200),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: AppBadge(
                              label: p.transactionId!,
                              icon: Icon(LucideIcons.indianRupee, size: 12, color: chipIcon),
                            ),
                          ),
                        ),
                      if (unverified) const AppBadge(label: 'Needs Verification', tone: BadgeTone.warning),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: Spacing.xs,
                      runSpacing: Spacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (nz(p.proofUrl) || (status == 'pending' && nz(p.transactionId)))
                          AppButton(
                            title: nz(p.proofUrl) ? 'View Screenshot' : 'Check UTR',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.outline,
                            onPressed: onPreview,
                            icon: Icon(LucideIcons.image, size: 14, color: Palette.blue[600]),
                          ),
                        // A ₹0 waiver is not money received: no receipt.
                        if (isPaid && p.amount > 0)
                          AppButton(
                            title: 'Receipt',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.outline,
                            onPressed: onReceipt,
                            icon: Icon(LucideIcons.receipt, size: 14, color: c.foreground),
                          ),
                        if (unverified || manualUnverified) ...[
                          AppButton(
                            title: mine ? 'Verifying...' : 'Verify',
                            size: ButtonSize.sm,
                            onPressed: () => onVerify('paid'),
                            loading: mine,
                            disabled: busy,
                            icon: const Icon(LucideIcons.badgeCheck, size: 14, color: Palette.white),
                            color: Palette.green[600],
                          ),
                          AppButton(
                            title: 'Reject',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.destructive,
                            onPressed: () => onVerify('failed'),
                            loading: mine,
                            disabled: busy,
                          ),
                        ] else if (!isPaid)
                          AppButton(
                            title: mine ? 'Marking...' : 'Mark Paid',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.outline,
                            onPressed: () => onVerify('paid'),
                            loading: mine,
                            disabled: busy,
                            icon: Icon(LucideIcons.circleCheck, size: 14, color: Palette.green[600]),
                          ),
                        if (status == 'pending' && s != null && toWhatsAppNumber(familyPhone(s)) != null)
                          AppButton(
                            title: 'WhatsApp',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.outline,
                            onPressed: onWhatsApp,
                            icon: Icon(LucideIcons.messageCircle, size: 14, color: Palette.green[600]),
                          ),
                      ],
                    ),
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
