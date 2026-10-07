/// "Fees due" cards for the student and parent fee screens: one card per unpaid month with its breakdown (plan,
/// discount, late fee, already paid) and a one-tap "Pay ₹X via UPI", plus a "Pay all dues" card that clears every
/// unpaid month with one UPI payment and one reference.
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/device_profile.dart';
import '../../lib/date_utils.dart';
import '../../lib/tuition_dues.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Text for the payment sheet under the amount: the formula for one month, the months (+ late fees) for several.
String? dueDetail(List<MonthDueState> months) {
  if (months.isEmpty) return null;
  if (months.length == 1) {
    final b = months.single.breakdown;
    return b != null && b.hasDetail ? b.formula : null;
  }
  final sameYear = months.every((m) => m.year == months.first.year);
  final names = sameYear ? '${months.map((m) => m.shortMonthName.substring(0, 1) + m.shortMonthName.substring(1).toLowerCase()).join(', ')} ${months.first.year}' : months.map((m) => '${m.monthName.substring(0, 3)} ${m.year}').join(', ');
  final late = months.fold<int>(0, (s, m) => s + (m.breakdown?.lateFeePaise ?? 0));
  return late > 0 ? '$names · incl. ${formatRupees(late)} late fee' : names;
}

class FeeDueCards extends ConsumerWidget {
  final StudentDuesSummary dues;
  final void Function(MonthDueState m) onPayMonth;
  final VoidCallback onPayAll;

  /// "Due on the 10th · ₹50 late fee after the 15th" (fee rules), shown under the cards.
  final String? rulesText;
  const FeeDueCards({super.key, required this.dues, required this.onPayMonth, required this.onPayAll, this.rulesText});

  static const _maxCards = 6;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final unpaid = dues.unpaidMonths.where((m) => m.amountPaise > 0).toList();
    if (unpaid.isEmpty) return const SizedBox.shrink();
    final total = unpaid.fold<int>(0, (s, m) => s + m.amountPaise);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Widget money(String text, {Color? color, double size = 14, FontWeight weight = FontWeight.w700}) =>
        Text(text, maxLines: 1, style: TextStyle(fontSize: size, fontWeight: weight, color: color ?? c.foreground, fontFeatures: const [FontFeature.tabularFigures()]));

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Expanded(
                child: AppText('Pending Dues', variant: TextVariant.subheading, fontWeight: FontWeight.w800, maxLines: 1),
              ),
              const SizedBox(width: Spacing.sm),
              AppBadge(
                label: '${unpaid.length} ${unpaid.length == 1 ? 'Month' : 'Months'}',
                tone: BadgeTone.neutral,
              ),
            ],
          ),
          const SizedBox(height: Spacing.md),

          // "Pay all dues in one go" settlement banner
          if (unpaid.length > 1) ...[
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xff141c2b) : Palette.slate[50],
                borderRadius: BorderRadius.circular(Radii.lg),
                border: Border.all(color: c.border.withValues(alpha: 0.6)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppText('Pay all dues in one go', variant: TextVariant.label, fontWeight: FontWeight.w800, maxLines: 1),
                            AppText('${unpaid.length} months combined · Single UPI reference', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                          ],
                        ),
                      ),
                      const SizedBox(width: Spacing.sm),
                      money(formatRupees(total), size: 17, weight: FontWeight.w900, color: c.foreground),
                    ],
                  ),
                  const SizedBox(height: Spacing.sm),
                  AppButton(
                    title: 'Pay via UPI',
                    onPressed: onPayAll,
                    fullWidth: true,
                    size: ButtonSize.sm,
                    color: isDark ? Palette.slate[100] : Palette.slate[900],
                    borderRadius: BorderRadius.circular(Radii.full),
                    icon: Icon(LucideIcons.zap, size: 14, color: isDark ? Palette.slate[900] : Palette.white),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Spacing.md),
          ],

          // Itemized list of months
          for (final (index, m) in unpaid.take(_maxCards).indexed) ...[
            if (index > 0) Container(height: hairline, color: c.border.withValues(alpha: 0.6), margin: const EdgeInsets.symmetric(vertical: Spacing.xs)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
              child: Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: m.status == MonthStatus.overdue ? Palette.rose[500] : Palette.indigo[500],
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText('${m.monthName} ${m.year}', variant: TextVariant.body, fontWeight: FontWeight.w700, maxLines: 1),
                        AppText(
                          m.status == MonthStatus.overdue ? 'Overdue' : 'Due this month',
                          variant: TextVariant.caption,
                          tone: m.status == MonthStatus.overdue ? TextTone.destructive : TextTone.muted,
                          maxLines: 1,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      money(formatRupees(m.amountPaise), size: 14, weight: FontWeight.w800),
                      const SizedBox(height: 2),
                      AppButton(
                        title: 'Pay via UPI',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        onPressed: () => onPayMonth(m),
                        borderRadius: BorderRadius.circular(Radii.full),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          if (unpaid.length > _maxCards) ...[
            const SizedBox(height: Spacing.sm),
            AppText('+ ${unpaid.length - _maxCards} more months. Use "Pay all dues" to clear them together.', variant: TextVariant.caption, tone: TextTone.muted),
          ],

          if (rulesText != null) ...[
            const SizedBox(height: Spacing.sm),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.muted.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(Radii.sm),
              ),
              child: Row(
                spacing: 6,
                children: [
                  Icon(LucideIcons.info, size: 12, color: c.mutedForeground),
                  Expanded(child: AppText(rulesText!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
