import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/date_utils.dart' show formatDateIST, getDaysAgoIST;
import '../../../lib/tuition_dues.dart';
import '../../../models/attendance.dart';
import '../../../models/enums.dart';
import '../../../models/marks.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

typedef WeeklySummary = ({int present, int late, int total, int marksCount, double? marksAvg, MonthStatus? fee});

/// Last 7 IST days (today included), same window as the backend's weekly-parent-summary cron.
/// Late counts as attended. Marks come from the dashboard's newest-5 per child.
// ponytail: marksCount tops out at 5 because the dashboard only loads 5 marks; widen that query if a child
// routinely gets more than 5 marks a week.
WeeklySummary computeWeeklySummary({required List<Attendance> attendance, required List<Marks> marks, MonthStatus? fee, DateTime? now}) {
  final from = getDaysAgoIST(6, now);
  final week = attendance.where((a) => a.date.compareTo(from) >= 0).toList();
  final pcts = [
    for (final m in marks)
      if (m.createdAt != null && formatDateIST(m.createdAt).compareTo(from) >= 0)
        m.score / (switch (m.exam?['total_marks']) { final num t when t != 0 => t, _ => 100 }) * 100,
  ];
  return (
    present: week.where((a) => a.status != AttendanceStatus.absent).length,
    late: week.where((a) => a.status == AttendanceStatus.late).length,
    total: week.length,
    marksCount: pcts.length,
    marksAvg: pcts.isEmpty ? null : pcts.reduce((a, b) => a + b) / pcts.length,
    fee: fee,
  );
}

({String label, Color color, IconData icon}) _fee(MonthStatus? s) => switch (s) {
      MonthStatus.paid => (label: 'Paid', color: Palette.emerald[600]!, icon: LucideIcons.circleCheckBig),
      MonthStatus.verifying => (label: 'Pending verification', color: Palette.amber[600]!, icon: LucideIcons.clock),
      MonthStatus.due || MonthStatus.overdue => (label: 'Due', color: Palette.rose[600]!, icon: LucideIcons.triangleAlert),
      MonthStatus.exempt => (label: 'Exempt', color: Palette.slate[500]!, icon: LucideIcons.circleCheckBig),
      _ => (label: 'No fee this month', color: Palette.slate[500]!, icon: LucideIcons.wallet),
    };

/// Compact "This week" glance for the selected child on the parent dashboard.
class WeeklySummaryCard extends ConsumerWidget {
  final WeeklySummary summary;
  const WeeklySummaryCard({super.key, required this.summary});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = summary;
    final fee = _fee(s.fee);
    final attColor = s.total == 0 ? c.mutedForeground : (s.present / s.total >= 0.75 ? Palette.green[600]! : Palette.amber[600]!);
    final avg = s.marksAvg;

    Widget metric(IconData icon, Color tint, String label, String value) => MergeSemantics(
          child: Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                child: Icon(icon, size: 18, color: tint),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(label, variant: TextVariant.caption, tone: TextTone.muted),
                    AppText(value, variant: TextVariant.label, fontWeight: FontWeight.w800),
                  ],
                ),
              ),
            ],
          ),
        );

    return AppCard(
      radius: BorderRadius.circular(Radii.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Container(width: 4, height: 20, decoration: BoxDecoration(color: Palette.violet[500], borderRadius: BorderRadius.circular(2))),
              const Expanded(child: AppText('This week', variant: TextVariant.heading, fontWeight: FontWeight.w800)),
              const AppText('Last 7 days', variant: TextVariant.caption, tone: TextTone.muted),
            ],
          ),
          metric(LucideIcons.clipboardCheck, attColor, 'Attendance', s.total == 0 ? 'No classes marked' : '${s.present}/${s.total} classes${s.late > 0 ? ' · ${s.late} late' : ''}'),
          metric(LucideIcons.trophy, Palette.blue[600]!, 'Marks added', avg == null ? 'No new marks' : '${s.marksCount} added · ${avg.round()}% avg'),
          metric(fee.icon, fee.color, 'Fees this month', fee.label),
        ],
      ),
    );
  }
}
