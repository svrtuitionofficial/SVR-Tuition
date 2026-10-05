/// "Fees due" cards for the student and parent fee screens: one card per unpaid month with its breakdown (plan,
/// discount, late fee, already paid) and a one-tap "Pay ₹X via UPI", plus a "Pay all dues" card that clears every
/// unpaid month with one UPI payment and one reference.
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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
    final unpaid = dues.unpaidMonths.where((m) => m.amountPaise > 0).toList();
    if (unpaid.isEmpty) return const SizedBox.shrink();
    final total = unpaid.fold<int>(0, (s, m) => s + m.amountPaise);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Widget money(String text, {Color? color, double size = 13, FontWeight weight = FontWeight.w600}) =>
        Text(text, maxLines: 1, style: TextStyle(fontSize: size, fontWeight: weight, color: color ?? c.foreground, fontFeatures: const [FontFeature.tabularFigures()]));

    Widget line(String label, String amount, {Color? color}) => Row(
          spacing: Spacing.sm,
          children: [
            Expanded(child: AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2)),
            money(amount, color: color),
          ],
        );

    Widget monthCard(MonthDueState m) {
      final b = m.breakdown;
      final overdue = m.status == MonthStatus.overdue;
      final tone = overdue ? Palette.rose[600]! : Palette.indigo[600]!;
      final part = (b?.alreadyPaidPaise ?? 0) > 0;
      return AppCard(
        key: ValueKey('due-${m.year}-${m.month}'),
        borderColor: tone.withValues(alpha: isDark ? 0.4 : 0.25),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Spacing.sm,
              runSpacing: Spacing.xs,
              children: [
                AppText('${m.monthName} ${m.year}', variant: TextVariant.subheading, fontWeight: FontWeight.w800, maxLines: 1),
                AppBadge(
                  label: part ? 'Balance due' : (overdue ? 'Overdue' : 'Due this month'),
                  tone: overdue ? BadgeTone.destructive : BadgeTone.info,
                ),
              ],
            ),
            if (b != null && b.hasDetail) ...[
              line('Monthly fee', formatRupees(b.basePaise)),
              if (b.discountPaise > 0) line(b.discountLabel ?? 'Discount', '− ${formatRupees(b.discountPaise)}', color: Palette.emerald[600]),
              if (b.lateFeePaise > 0) line('Late fee', '+ ${formatRupees(b.lateFeePaise)}', color: Palette.rose[600]),
              if (b.alreadyPaidPaise > 0) line('Already paid', '− ${formatRupees(b.alreadyPaidPaise)}', color: Palette.emerald[600]),
              Container(height: hairline, color: c.border),
            ],
            Row(
              spacing: Spacing.sm,
              children: [
                const Expanded(child: AppText('To pay', variant: TextVariant.label, fontWeight: FontWeight.w700)),
                money(formatRupees(m.amountPaise), size: 18, weight: FontWeight.w900, color: tone),
              ],
            ),
            AppButton(
              title: 'Pay ${formatRupees(m.amountPaise)} via UPI',
              onPressed: () => onPayMonth(m),
              fullWidth: true,
              color: tone,
              borderRadius: BorderRadius.circular(Radii.full),
              icon: const Icon(LucideIcons.zap, size: 15, color: Palette.white),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        SectionHeader(title: 'Fees due', subtitle: unpaid.length == 1 ? '1 month to pay' : '${unpaid.length} months to pay'),
        if (unpaid.length > 1)
          AppCard(
            color: isDark ? const Color.fromRGBO(16, 185, 129, 0.08) : Palette.emerald[50],
            borderColor: isDark ? const Color.fromRGBO(16, 185, 129, 0.35) : Palette.emerald[200],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Row(
                  spacing: Spacing.sm,
                  children: [
                    Icon(LucideIcons.layers, size: 18, color: Palette.emerald[700]),
                    const Expanded(child: AppText('Pay all dues in one go', variant: TextVariant.label, fontWeight: FontWeight.w800, maxLines: 2)),
                    money(formatRupees(total), size: 18, weight: FontWeight.w900, color: Palette.emerald[700]),
                  ],
                ),
                AppText(dueDetail(unpaid) ?? '', variant: TextVariant.small, tone: TextTone.muted, maxLines: 3),
                AppButton(
                  title: 'Pay ${formatRupees(total)} via UPI',
                  onPressed: onPayAll,
                  fullWidth: true,
                  color: Palette.emerald[600],
                  borderRadius: BorderRadius.circular(Radii.full),
                  icon: const Icon(LucideIcons.zap, size: 15, color: Palette.white),
                ),
              ],
            ),
          ),
        for (final m in unpaid.take(_maxCards)) monthCard(m),
        if (unpaid.length > _maxCards)
          AppText('+ ${unpaid.length - _maxCards} more months. Use "Pay all dues" to clear them together.', variant: TextVariant.caption, tone: TextTone.muted),
        if (rulesText != null)
          Row(
            spacing: 6,
            children: [
              Icon(LucideIcons.info, size: 13, color: c.mutedForeground),
              Expanded(child: AppText(rulesText!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3)),
            ],
          ),
      ],
    );
  }
}
