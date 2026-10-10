/// "Fee Tracker" card of the student Payments screen: year pills, legend and the 12-month grid.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/payment_status.dart' show paymentMethodLabel;
import '../../../lib/tuition_dues.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

const _monthRows = [
  [1, 2, 3, 4],
  [5, 6, 7, 8],
  [9, 10, 11, 12],
];

class FeeTrackerCard extends ConsumerWidget {
  final StudentDuesSummary dues;
  final String yearFilter;
  final ValueChanged<String> onYearChanged;
  final void Function(PaymentJson record) onShowReceipt;
  final void Function(MonthDueState m) onPayMonth;

  const FeeTrackerCard({
    super.key,
    required this.dues,
    required this.yearFilter,
    required this.onYearChanged,
    required this.onShowReceipt,
    required this.onPayMonth,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final rowHeight = math.max(72.0, textScaler.scale(56.0) + 16.0);

    Widget dot(Color color, [double size = 6]) => Container(width: size, height: size, decoration: BoxDecoration(color: color, shape: BoxShape.circle));

    // Text yields to the icon when a 60 dp cell cannot hold "Review" at 1.6× text scale.
    Widget cellBadge(List<Widget> children) => Row(mainAxisSize: MainAxisSize.min, spacing: 3, children: [for (final w in children) w is AppText ? Flexible(child: w) : w]);

    Widget monthCell(int m) {
      final state = dues.months[m - 1];
      Color bg = c.muted;
      Color borderColor = c.cardBorder;
      Color titleColor = c.foreground;
      Widget statusBadge;

      switch (state.status) {
        case MonthStatus.paid:
          bg = isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : const Color(0xffecfdf5);
          borderColor = isDark ? const Color.fromRGBO(16, 185, 129, 0.35) : const Color(0xffa7f3d0);
          titleColor = isDark ? Palette.emerald[300]! : Palette.emerald[800]!;
          statusBadge = cellBadge([
            Icon(LucideIcons.circleCheck, size: 12, color: Palette.emerald[600]),
            AppText('Paid', variant: TextVariant.caption, color: isDark ? Palette.emerald[300] : Palette.emerald[700], fontWeight: FontWeight.w700, fontSize: 11, maxLines: 1),
          ]);
        case MonthStatus.verifying:
          bg = isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : const Color(0xfffffbeb);
          borderColor = isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : const Color(0xfffde68a);
          titleColor = isDark ? Palette.amber[300]! : Palette.amber[800]!;
          statusBadge = cellBadge([
            Icon(LucideIcons.clock, size: 12, color: Palette.amber[600]),
            AppText('Review', variant: TextVariant.caption, color: isDark ? Palette.amber[300] : Palette.amber[700], fontWeight: FontWeight.w700, fontSize: 11, maxLines: 1),
          ]);
        case MonthStatus.overdue:
          bg = isDark ? const Color.fromRGBO(244, 63, 94, 0.1) : const Color(0xfffff1f2);
          borderColor = isDark ? const Color.fromRGBO(244, 63, 94, 0.35) : const Color(0xfffecdd3);
          titleColor = isDark ? const Color(0xfffda4af) : Palette.rose[700]!;
          statusBadge = cellBadge([
            dot(Palette.rose[500]!),
            AppText('Due', variant: TextVariant.caption, color: isDark ? const Color(0xfffda4af) : Palette.rose[700], fontWeight: FontWeight.w700, fontSize: 11, maxLines: 1),
          ]);
        case MonthStatus.due:
          bg = isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : const Color(0xffeef2ff);
          borderColor = isDark ? const Color.fromRGBO(99, 102, 241, 0.45) : const Color(0xffc7d2fe);
          titleColor = isDark ? Palette.indigo[300]! : Palette.indigo[800]!;
          statusBadge = cellBadge([
            dot(Palette.indigo[500]!),
            AppText('Current', variant: TextVariant.caption, color: isDark ? Palette.indigo[300] : Palette.indigo[700], fontWeight: FontWeight.w700, fontSize: 11, maxLines: 1),
          ]);
        case MonthStatus.upcoming:
          bg = isDark ? const Color.fromRGBO(255, 255, 255, 0.02) : const Color(0xfff8fafc);
          borderColor = isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[200]!;
          titleColor = c.mutedForeground;
          statusBadge = cellBadge([const AppText('Advance', variant: TextVariant.caption, tone: TextTone.muted, fontWeight: FontWeight.w600, fontSize: 10, maxLines: 1)]);
        case MonthStatus.exempt:
        case MonthStatus.notEnrolled:
          bg = isDark ? const Color.fromRGBO(255, 255, 255, 0.01) : c.muted;
          borderColor = Colors.transparent;
          titleColor = c.mutedForeground;
          statusBadge = const AppText('—', variant: TextVariant.small, tone: TextTone.muted, fontWeight: FontWeight.w600, fontSize: 12);
      }

      final content = Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: Spacing.xs, horizontal: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.md), border: Border.all(color: borderColor, width: 1.5)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 4,
          children: [
            AppText(state.shortMonthName, variant: TextVariant.caption, color: titleColor, fontWeight: FontWeight.w800, fontSize: 12, style: const TextStyle(letterSpacing: 0.5)),
            statusBadge,
            // How it was settled: a tutor's cash/offline entry reads "Cash" here, an approved UPI payment "UPI".
            if (state.status == MonthStatus.paid && state.paymentRecord != null)
              AppText(paymentMethodLabel(state.paymentRecord!['payment_method']), variant: TextVariant.caption, tone: TextTone.muted, fontSize: 9.5, maxLines: 1),
          ],
        ),
      );

      final record = state.paymentRecord;
      if (state.status == MonthStatus.paid && record != null) {
        return Expanded(child: Tap(onTap: () => onShowReceipt(record), semanticsLabel: '${state.shortMonthName} paid, view receipt', child: content));
      }
      if (state.canPay) {
        return Expanded(child: Tap(onTap: () => onPayMonth(state), semanticsLabel: 'Pay fee for ${state.shortMonthName}', child: content));
      }
      return Expanded(child: content);
    }

    Widget legend(Color color, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [dot(color, 7), AppText(label, variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11)],
        );

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: Spacing.xs, right: Spacing.xs, top: Spacing.xs, bottom: Spacing.sm),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Flexible(child: AppText('Fee Tracker', variant: TextVariant.label, fontWeight: FontWeight.w800, fontSize: 16, maxLines: 1)),
                // Integrated Year Pills
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        for (final y in dues.availableYears)
                          () {
                            final isSelected = '$y' == yearFilter;
                            return Semantics(
                              button: true,
                              selected: isSelected,
                              child: Material(
                                color: isSelected ? c.primary : (isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!),
                                borderRadius: BorderRadius.circular(Radii.full),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => onYearChanged('$y'),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                    child: AppText('$y', variant: TextVariant.caption, fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600, color: isSelected ? Palette.white : c.mutedForeground, fontSize: 12),
                                  ),
                                ),
                              ),
                            );
                          }(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Minimal Clean Legend
          Container(
            margin: const EdgeInsets.only(bottom: Spacing.xs),
            padding: const EdgeInsets.only(left: Spacing.xs, right: Spacing.xs, bottom: Spacing.sm),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(width: hairline, color: c.border))),
            child: Wrap(
              alignment: WrapAlignment.spaceAround,
              spacing: Spacing.sm,
              runSpacing: Spacing.xs,
              children: [
                legend(Palette.emerald[500]!, 'Paid'),
                legend(Palette.rose[500]!, 'Due'),
                legend(Palette.indigo[500]!, 'Current'),
                legend(Palette.slate[400]!, 'Advance'),
              ],
            ),
          ),

          // Month Grid
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Column(
              spacing: Spacing.sm,
              children: [
                // Scaled height per row guarantees instant O(1) single-pass layout without expensive IntrinsicHeight passes.
                for (final row in _monthRows)
                  SizedBox(
                    height: rowHeight,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [for (final m in row) monthCell(m)]),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
