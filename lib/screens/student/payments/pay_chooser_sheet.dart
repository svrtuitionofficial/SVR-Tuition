/// "Choose Fee Period" quick-pay chooser sheet of the student Payments screen (Modern & Non-Texty).
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/date_utils.dart';
import '../../../lib/tuition_dues.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

/// Each option pops the sheet first, then hands off to the payment modal.
Future<void> showPayChooserSheet(
  BuildContext context, {
  required StudentDuesSummary dues,
  required VoidCallback onPayTotalOutstanding,
  required VoidCallback onPayBackDues,
  required void Function(MonthDueState m) onPayMonth,
}) =>
    showAppSheet<void>(
      context,
      title: 'Choose Fee Period',
      builder: (ctx) => _PayChooser(
        dues: dues,
        pick: (VoidCallback action) {
          Navigator.of(ctx).pop();
          action();
        },
        onPayTotalOutstanding: onPayTotalOutstanding,
        onPayBackDues: onPayBackDues,
        onPayMonth: onPayMonth,
      ),
    );

class _PayChooser extends ConsumerWidget {
  final StudentDuesSummary dues;
  final void Function(VoidCallback action) pick;
  final VoidCallback onPayTotalOutstanding;
  final VoidCallback onPayBackDues;
  final void Function(MonthDueState m) onPayMonth;
  const _PayChooser({required this.dues, required this.pick, required this.onPayTotalOutstanding, required this.onPayBackDues, required this.onPayMonth});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);

    Widget option({
      required Color borderColor,
      required Color bg,
      required Color dotColor,
      required Color pillColor,
      required String pill,
      required String title,
      required String amount,
      required Color amountColor,
      required Widget button,
      required VoidCallback onTap,
    }) =>
        Tap(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: borderColor, width: 1.5)),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Container(width: 6, height: 6, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                          Flexible(child: Text(pill, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 0.2, color: pillColor))),
                        ],
                      ),
                      Padding(padding: const EdgeInsets.only(top: 2), child: AppText(title, variant: TextVariant.heading, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 6,
                  children: [AppText(amount, variant: TextVariant.heading, color: amountColor, fontWeight: FontWeight.w800), button],
                ),
              ],
            ),
          ),
        );

    final current = dues.currentMonthState;
    final oldest = dues.oldestUnpaidMonth;
    final next = dues.nextMonthState;
    final overdueCount = dues.unpaidMonths.where((m) => m.status == MonthStatus.overdue).length;
    const pillPad = EdgeInsets.symmetric(horizontal: 14);

    final options = <Widget>[
          // Option 1: Total Outstanding Dues (Bulk)
          if (dues.unpaidMonths.length > 1)
            option(
              borderColor: isDark ? const Color.fromRGBO(244, 63, 94, 0.5) : const Color(0xfff43f5e),
              bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : const Color(0xfffff1f2),
              dotColor: Palette.rose[600]!,
              pillColor: isDark ? const Color(0xfffda4af) : Palette.rose[700]!,
              pill: 'All Outstanding (${dues.unpaidMonths.length} Months)',
              title: 'Clear Total Balance',
              amount: formatRupees(dues.totalDuePaise),
              amountColor: Palette.rose[600]!,
              onTap: () => pick(onPayTotalOutstanding),
              button: AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay All', size: ButtonSize.sm, onPressed: () => pick(onPayTotalOutstanding), icon: const Icon(LucideIcons.arrowRight, size: 13, color: Palette.white), color: Palette.rose[600], padding: pillPad),
            ),

          // Option 2: Past Back Dues Only
          if (dues.previousDuesPaise > 0 && dues.previousDuesPaise != dues.totalDuePaise)
            option(
              borderColor: isDark ? const Color.fromRGBO(245, 158, 11, 0.5) : const Color(0xfffde68a),
              bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : const Color(0xfffffbeb),
              dotColor: Palette.amber[600]!,
              pillColor: isDark ? Palette.amber[300]! : Palette.amber[800]!,
              pill: 'Back Dues ($overdueCount Months)',
              title: 'Past Arrears Only',
              amount: formatRupees(dues.previousDuesPaise),
              amountColor: Palette.amber[600]!,
              onTap: () => pick(onPayBackDues),
              button: AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay Back Dues', size: ButtonSize.sm, onPressed: () => pick(onPayBackDues), icon: const Icon(LucideIcons.arrowRight, size: 13, color: Palette.white), color: Palette.amber[600], padding: pillPad),
            ),

          // Option 3: Current Month
          if (current != null && current.status == MonthStatus.due)
            option(
              borderColor: isDark ? const Color.fromRGBO(99, 102, 241, 0.4) : const Color(0xffc7d2fe),
              bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.08) : const Color(0xffeef2ff),
              dotColor: Palette.indigo[600]!,
              pillColor: isDark ? Palette.indigo[300]! : Palette.indigo[700]!,
              pill: 'Current Month',
              title: '${current.monthName} ${current.year}',
              amount: formatRupees(current.amountPaise),
              amountColor: Palette.indigo[600]!,
              onTap: () => pick(() => onPayMonth(current)),
              button: AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay This Mo', size: ButtonSize.sm, onPressed: () => pick(() => onPayMonth(current)), color: Palette.indigo[600], padding: pillPad),
            ),

          // Option 4: Oldest Single Due Month
          if (oldest != null && !identical(oldest, current) && dues.unpaidMonths.length > 1)
            option(
              borderColor: c.cardBorder,
              bg: c.card,
              dotColor: Palette.slate[500]!,
              pillColor: c.mutedForeground,
              pill: 'Oldest Single Month',
              title: '${oldest.monthName} ${oldest.year}',
              amount: formatRupees(oldest.amountPaise),
              amountColor: c.foreground,
              onTap: () => pick(() => onPayMonth(oldest)),
              button: AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay 1 Month', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => pick(() => onPayMonth(oldest)), padding: pillPad),
            ),

          // Option 5: Next Month Advance
          if (next != null && next.status != MonthStatus.paid && next.status != MonthStatus.verifying)
            option(
              borderColor: c.cardBorder,
              bg: c.card,
              dotColor: Palette.slate[500]!,
              pillColor: c.mutedForeground,
              pill: 'Advance Payment',
              title: '${next.monthName} ${next.year}',
              amount: formatRupees(next.amountPaise),
              amountColor: c.foreground,
              onTap: () => pick(() => onPayMonth(next)),
              button: AppButton(borderRadius: BorderRadius.circular(Radii.full), title: 'Pay Advance', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => pick(() => onPayMonth(next)), padding: pillPad),
            ),
    ];

    return Padding(
      padding: const EdgeInsets.only(top: Spacing.xs),
      // Everything paid and the next month already settled: an empty sheet looks broken.
      child: options.isEmpty
          ? const EmptyState(title: 'Nothing to pay right now', description: 'Every month up to next month is cleared. New dues show up here automatically.')
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: options),
    );
  }
}
