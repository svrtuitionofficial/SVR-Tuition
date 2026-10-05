import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart' show formatDisplayDate, formatRupees, getStartOfMonthIST, getTodayIST;
import '../../../lib/share.dart' show shareTextFiles;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'growth_math.dart';
import 'growth_widgets.dart';

const growthMigration = '20261006_admin_control.sql';

enum GrowthPeriod { thisMonth, lastMonth, last3, last12 }

const _periodLabels = {GrowthPeriod.thisMonth: 'This month', GrowthPeriod.lastMonth: 'Last month', GrowthPeriod.last3: '3 months', GrowthPeriod.last12: '12 months'};

String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Profitability window for a period (IST dates).
({String from, String to}) periodRange(GrowthPeriod p, String today) {
  final t = DateTime.parse(today);
  return switch (p) {
    GrowthPeriod.thisMonth => (from: getStartOfMonthIST(t), to: today),
    GrowthPeriod.lastMonth => (from: _iso(DateTime(t.year, t.month - 1, 1)), to: _iso(DateTime(t.year, t.month, 0))),
    GrowthPeriod.last3 => (from: _iso(DateTime(t.year, t.month - 2, 1)), to: today),
    GrowthPeriod.last12 => (from: _iso(DateTime(t.year, t.month - 11, 1)), to: today),
  };
}

String _count(int v) => '$v';
String _money(int v) => formatRupees(v);

/// Admin › Growth: retention cohorts, churn, lifetime value, batch profitability, revenue forecast, seat fill and the
/// admissions funnel. Every number opens the students behind it; CSV export from the top bar.
class GrowthScreen extends HookConsumerWidget {
  const GrowthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final period = useState(GrowthPeriod.thisMonth);
    final range = periodRange(period.value, getTodayIST());
    final data = useAsyncData(
      () async => GrowthData.fromJson(Map<String, dynamic>.from(await supabase.rpc('admin_growth', params: {'p_months': 12, 'p_from': range.from, 'p_to': range.to}) as Map)),
      keys: [period.value],
    );
    final exporting = useState(false);

    Future<void> export() async {
      final d = data.data;
      if (d == null || exporting.value) return;
      exporting.value = true;
      try {
        final ok = await shareTextFiles(growthCsv(d), 'text/csv', title: 'Growth analytics');
        if (ok) toast.success('Growth analytics exported', '5 CSV files: monthly, cohorts, profit, LTV, seat fill.');
      } catch (e) {
        toast.error('Export failed', errorMessage(e));
      } finally {
        if (context.mounted) exporting.value = false;
      }
    }

    void openList(String title, String kind, String key, {String Function(int)? format, bool period = false}) {
      showAppSheet<void>(
        context,
        title: title,
        scroll: false,
        builder: (_) => GrowthListSheet(kind: kind, keyValue: key, format: format ?? _count, from: period ? range.from : null, to: period ? range.to : null),
      );
    }

    Widget body;
    if (data.error != null && isMissingSchema(data.error)) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: SetupNeededState(migration: growthMigration, feature: 'Growth analytics', onRetry: data.refetch));
    } else if (data.data == null) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: data.error != null ? ErrorState(error: data.error, onRetry: data.refetch) : const SkeletonList(count: 5));
    } else {
      body = GrowthView(
        data: data.data!,
        period: period.value,
        onPeriod: (p) => period.value = p,
        onList: openList,
        onRefresh: data.refresh,
        onOpenRisk: () => context.push('/admin/analytics'),
        onOpenAdmissions: () => context.push('/admin/admissions'),
      );
    }
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Growth', actions: [
        AppIconButton(icon: const Icon(LucideIcons.download, size: 20), accessibilityLabel: 'Export CSV', onPressed: data.data == null || exporting.value ? null : export),
      ]),
      body: body,
    );
  }
}

typedef OpenGrowthList = void Function(String title, String kind, String key, {String Function(int)? format, bool period});

/// Growth body (layout-tested).
class GrowthView extends ConsumerWidget {
  final GrowthData data;
  final GrowthPeriod period;
  final ValueChanged<GrowthPeriod> onPeriod;
  final OpenGrowthList onList;
  final Future<void> Function() onRefresh;
  final VoidCallback onOpenRisk;
  final VoidCallback onOpenAdmissions;
  const GrowthView({super.key, required this.data, required this.period, required this.onPeriod, required this.onList, required this.onRefresh, required this.onOpenRisk, required this.onOpenAdmissions});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final d = data;
    final current = d.series.isEmpty ? null : d.series.last;
    final last = d.lastComplete;
    final forecast = forecastRevenue(d.completeMonths, planMonthly: d.planMonthly);
    final fromPlans = (d.planMonthly ?? 0) > 0;
    final future = d.series.isEmpty ? <String>[] : nextMonths(d.series.last.month);
    final avgChurn = averageChurn(d.completeMonths.length > 6 ? d.completeMonths.sublist(d.completeMonths.length - 6) : d.completeMonths);
    final revenueValues = [for (final m in d.series) m.revenue.toDouble(), for (final f in forecast) f.toDouble()];
    final revenueLabels = [for (final m in d.series) monthLabel(m.month), for (final f in future) monthLabel(f)];
    final profitTotal = d.profit.fold(0, (s, p) => s + p.profit);

    Widget card(String title, String? subtitle, List<Widget> children, {Widget? right}) => AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: [CardHeader(title: title, subtitle: subtitle, right: right), ...children]),
        );

    final sections = <Widget>[
      Segmented<GrowthPeriod>(
        value: period,
        scrollable: true,
        options: [for (final p in GrowthPeriod.values) SegmentOption(value: p, label: _periodLabels[p]!)],
        onChanged: onPeriod,
      ),
      StatGrid(children: [
        StatTile(
          label: 'Active this month',
          value: '${current?.active ?? 0}',
          sub: '${d.activeStudents} enrolled accounts',
          icon: const Icon(LucideIcons.users, size: 18),
          onTap: current == null ? null : () => onList('Active in ${monthLabel(current.month, long: true)}', 'active', current.month, format: (v) => '$v days'),
        ),
        StatTile(
          label: 'Churn last month',
          value: last?.churnPct == null ? '—' : '${last!.churnPct!.toStringAsFixed(1)}%',
          sub: last == null ? null : '${last.churned} stopped attending${avgChurn == null ? '' : ' · avg ${avgChurn.toStringAsFixed(1)}%'}',
          icon: const Icon(LucideIcons.userMinus, size: 18),
          onTap: last == null ? null : () => onList('Stopped attending in ${monthLabel(last.month, long: true)}', 'churned', last.month),
        ),
        StatTile(
          label: 'Average LTV',
          value: formatRupees(d.averageLtv),
          sub: '${d.payingStudents} paying students',
          icon: const Icon(LucideIcons.gem, size: 18),
          onTap: () => onList('Lifetime value', 'ltv', '', format: _money),
        ),
        StatTile(
          label: 'Collected last month',
          value: formatRupees(last?.revenue ?? 0),
          sub: last == null ? null : '${last.payers} payers',
          icon: const Icon(LucideIcons.indianRupee, size: 18),
          onTap: last == null ? null : () => onList('Paid in ${monthLabel(last.month, long: true)}', 'payers', last.month, format: _money),
        ),
        StatTile(
          label: 'Forecast next month',
          value: formatRupees(forecast.first),
          sub: fromPlans ? 'From fee plans of active students' : '3-month average · all active paying: ${formatRupees(d.expectedMonthly)}',
          icon: const Icon(LucideIcons.trendingUp, size: 18),
        ),
      ]),
      card('Collections', 'Fees received per month · hollow bars are the forecast (${fromPlans ? 'fee plans of active students' : 'average of the last 3 full months'})', [
        BarChart(
          values: revenueValues,
          labels: revenueLabels,
          ghost: {for (var i = d.series.length; i < revenueValues.length; i++) i},
          color: Palette.emerald[600]!,
          format: (v) => formatRupees(v),
          semanticLabel: 'Collections by month, latest ${formatRupees(current?.revenue ?? 0)}',
          onTap: (i) {
            if (i < d.series.length) onList('Paid in ${monthLabel(d.series[i].month, long: true)}', 'payers', d.series[i].month, format: _money);
          },
        ),
      ]),
      card('Active students & churn', 'Active = attended at least once that month · tap a bar for the names', [
        BarChart(
          values: [for (final m in d.series) m.active.toDouble()],
          labels: [for (final m in d.series) monthLabel(m.month)],
          color: Palette.blue[600]!,
          format: (v) => '${v.round()}',
          semanticLabel: 'Active students by month',
          onTap: (i) => onList('Active in ${monthLabel(d.series[i].month, long: true)}', 'active', d.series[i].month, format: (v) => '$v days'),
        ),
        Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [
          for (final m in d.completeMonths.reversed.take(6))
            if (m.churnPct != null)
              AppChip(
                label: '${monthLabel(m.month)} · ${m.churnPct!.toStringAsFixed(0)}% churn',
                selected: false,
                outline: true,
                onTap: () => onList('Stopped attending in ${monthLabel(m.month, long: true)}', 'churned', m.month),
              ),
        ]),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(title: 'Students at risk of dropping out', size: ButtonSize.sm, variant: ButtonVariant.ghost, icon: const Icon(LucideIcons.radar, size: 14), onPressed: onOpenRisk),
        ),
      ]),
      card('Retention by join month', '% of each month\'s new students still attending N months later · tap a cell', [
        if (d.cohorts.isEmpty) const AppText('No students joined in the last 12 months.', variant: TextVariant.caption, tone: TextTone.muted) else _CohortTable(cohorts: d.cohorts, onTap: (cohort, k) => onList('${monthLabel(cohort.month, long: true)} joiners · month $k', 'cohort', '${cohort.month}:$k', format: (v) => v > 0 ? '$v days' : 'absent')),
      ]),
      card(
        'Batch profitability',
        'Fees collected − tutor payroll − share of expenses · ${formatDisplayDate(d.from, 'd MMM')} – ${formatDisplayDate(d.to, 'd MMM y')}',
        [
          if (d.profit.isEmpty) const AppText('No active batches.', variant: TextVariant.caption, tone: TextTone.muted),
          for (final p in [...d.profit]..sort((a, b) => b.profit.compareTo(a.profit)))
            InkWell(
              borderRadius: BorderRadius.circular(Radii.md),
              onTap: () => onList('${p.name} · fees paid', 'batch', p.batchId, format: _money, period: true),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                child: Row(spacing: Spacing.sm, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      AppText(p.name, variant: TextVariant.label, maxLines: 1),
                      AppText('${formatRupees(p.fees)} − ${formatRupees(p.payroll)} − ${formatRupees(p.expenses)} · ${p.students} students',
                          variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                    ]),
                  ),
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    AppText(formatRupees(p.profit), variant: TextVariant.label, tone: p.profit < 0 ? TextTone.destructive : TextTone.success),
                    if (p.margin != null) AppText('${p.margin!.toStringAsFixed(0)}%', variant: TextVariant.small, tone: TextTone.muted),
                  ]),
                ]),
              ),
            ),
          if (d.profit.isNotEmpty) AppText('Total ${formatRupees(profitTotal)}${d.unassignedFees > 0 ? ' · ${formatRupees(d.unassignedFees)} paid by students without a batch' : ''}', variant: TextVariant.caption, tone: TextTone.muted),
        ],
      ),
      card('Lifetime value by batch', 'Total fees ever paid ÷ students ever enrolled', [
        if (d.ltvByBatch.isEmpty) const AppText('No fees recorded yet.', variant: TextVariant.caption, tone: TextTone.muted),
        for (final b in d.ltvByBatch.take(15))
          ListRow(
            title: b.name,
            subtitle: '${b.students} students · ${formatRupees(b.total)} total${b.isActive ? '' : ' · inactive batch'}',
            right: AppText(formatRupees(b.average), variant: TextVariant.label),
            padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: Spacing.xs),
            onTap: () => onList('${b.name} · lifetime value', 'ltv', b.batchId, format: _money),
          ),
        if (d.ltvBySource != null && d.ltvBySource!.isNotEmpty) ...[
          const AppText('By admission source', variant: TextVariant.label),
          for (final s in d.ltvBySource!) KeyValue(label: '${s.source} (${s.students})', value: formatRupees(s.average)),
        ],
      ]),
      card('Seat fill', 'Active students vs batch capacity · bars: attendees, last 6 months', [
        if (d.seatFill.isEmpty) const AppText('No active batches.', variant: TextVariant.caption, tone: TextTone.muted),
        for (final s in d.seatFill)
          InkWell(
            onTap: () => onList('${s.name} · students', 'batch', s.batchId, format: _money, period: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [
                Row(children: [
                  Expanded(child: AppText(s.name, variant: TextVariant.label, maxLines: 1)),
                  AppText('${s.active}/${s.capacity ?? '—'}${s.fillPct == null ? '' : ' · ${s.fillPct!.toStringAsFixed(0)}%'}', variant: TextVariant.caption, tone: TextTone.muted),
                ]),
                Meter(fraction: (s.fillPct ?? 0) / 100, color: (s.fillPct ?? 0) > 100 ? c.destructive : ((s.fillPct ?? 0) >= 80 ? c.success : c.primary)),
                _Spark(values: s.trend, color: c.mutedForeground),
              ]),
            ),
          ),
      ]),
      if (d.funnel != null && d.funnel!.isNotEmpty)
        card('Admissions funnel', 'Enquiries by stage', [
          for (final (label, n) in funnelStages(d.funnel!))
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [
              Row(children: [Expanded(child: AppText(label, variant: TextVariant.label, maxLines: 1)), AppText('$n', variant: TextVariant.label)]),
              Meter(fraction: n / d.funnel!.values.fold(1, (a, b) => a > b ? a : b), color: Palette.violet[600]!),
            ]),
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(title: 'Open admissions', size: ButtonSize.sm, variant: ButtonVariant.ghost, icon: const Icon(LucideIcons.arrowRight, size: 14), onPressed: onOpenAdmissions),
          ),
        ]),
    ];

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
        itemCount: sections.length,
        itemBuilder: (_, i) => Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : Spacing.md), child: sections[i]),
      ),
    );
  }
}

class _CohortTable extends ConsumerWidget {
  final List<Cohort> cohorts;
  final void Function(Cohort, int) onTap;
  const _CohortTable({required this.cohorts, required this.onTap});

  static const cell = 52.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final cols = cohorts.fold<int>(0, (m, x) => x.active.length > m ? x.active.length : m);
    Widget box(Widget child, {Color? color, double width = cell, VoidCallback? onTap}) => GestureDetector(
          onTap: onTap,
          child: Container(
            width: width,
            height: 34,
            margin: const EdgeInsets.all(1),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
            child: FittedBox(fit: BoxFit.scaleDown, child: child),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          box(const AppText('Joined', variant: TextVariant.small, tone: TextTone.muted), width: 76),
          box(const AppText('Size', variant: TextVariant.small, tone: TextTone.muted), width: 40),
          for (var k = 0; k < cols; k++) box(AppText('M$k', variant: TextVariant.small, tone: TextTone.muted)),
        ]),
        for (final co in cohorts.reversed)
          Row(children: [
            box(AppText(monthLabel(co.month), variant: TextVariant.small), width: 76),
            box(AppText('${co.size}', variant: TextVariant.small), width: 40),
            for (var k = 0; k < cols; k++)
              co.retention(k) == null
                  ? box(const SizedBox.shrink())
                  : box(
                      AppText('${co.retention(k)!.round()}%', variant: TextVariant.small, color: co.retention(k)! >= 60 ? Palette.white : c.foreground),
                      color: c.primary.withValues(alpha: 0.08 + 0.85 * (co.retention(k)! / 100).clamp(0.0, 1.0)),
                      onTap: () => onTap(co, k),
                    ),
          ]),
      ]),
    );
  }
}

/// Tiny bar sparkline (no labels).
class _Spark extends StatelessWidget {
  final List<int> values;
  final Color color;
  const _Spark({required this.values, required this.color});

  @override
  Widget build(BuildContext context) {
    final max = values.fold<int>(1, (m, v) => v > m ? v : m);
    return SizedBox(
      height: 16,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, spacing: 3, children: [
        for (final v in values)
          Expanded(child: FractionallySizedBox(heightFactor: (v / max).clamp(0.06, 1.0), child: DecoratedBox(decoration: BoxDecoration(color: color.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2))))),
      ]),
    );
  }
}
