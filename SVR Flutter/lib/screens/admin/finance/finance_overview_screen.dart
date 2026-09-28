import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart' show formatRupees, getTodayIST;
import '../../../lib/finance.dart';
import '../../../lib/haptics.dart';
import '../../../lib/isolates.dart';
import '../../../lib/monitoring.dart';
import '../../../lib/share.dart';
import '../../../shell/role_shell.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'finance_data.dart';
import 'finance_widgets.dart';

/// Top-level so the isolate closure captures plain data only (never hook state or widgets).
Future<String> _buildCsv(DateRange r, FinanceSummary s, FinanceData d) =>
    runHeavy(() => financeCsv(r: r, s: s, fees: d.fees, entries: d.entries, studentNames: d.names, budgets: d.budgets), size: (d.fees.length + d.entries.length) * 160);

/// Everything the overview derives from one fetch for one period.
class FinanceView {
  final FinanceSummary s, previous;
  final List<MonthBucket> months;
  final List<BudgetLine> budgets;
  final List<FinanceEntry> top;
  final List<FinanceTxn> ledger;
  const FinanceView({required this.s, required this.previous, required this.months, required this.budgets, required this.top, required this.ledger});

  factory FinanceView.of(FinanceData d, DateRange r, String today) {
    final s = summarizeFinance(d.fees, d.entries, r);
    return FinanceView(
      s: s,
      previous: summarizeFinance(d.fees, d.entries, previousRange(r)),
      months: monthBuckets(d.fees, d.entries, chartWindow(r, today).end),
      budgets: budgetLines(s.expenseByCategory, d.budgets, r),
      top: topExpenses(d.entries, r),
      ledger: mergedLedger(d.fees, d.entries, r, d.names),
    );
  }
}

/// Admin Finance overview (`/admin/finance`): income vs expenses for a period, budgets, cashbook, CSV export.
class FinanceOverviewScreen extends HookConsumerWidget {
  const FinanceOverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final period = useValueListenable(financePeriod);
    final revision = useValueListenable(financeRevision);
    final today = getTodayIST();
    final range = resolvePeriod(period.kind, today, period.custom);

    final q = useAsyncData<FinanceData>(
      () => fetchFinance(fetchWindow(range, today)),
      cacheKey: 'admin:finance:overview:${range.key}',
      keys: [range.key, revision],
      decode: FinanceData.fromJson,
      encode: (d) => d.toJson(),
    );
    final d = q.data;
    final view = useMemoized(() => d == null ? null : FinanceView.of(d, range, today), [d, range.key]);
    final exporting = useState(false);

    Future<void> export() async {
      if (d == null || view == null || exporting.value) return;
      exporting.value = true;
      try {
        final csv = await _buildCsv(range, view.s, d);
        if (await shareTextFile(csv, 'svr-finance-${range.start}-to-${range.end}.csv', 'text/csv')) toast.success('Finance report ready', rangeLabel(range));
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Could not export', errorMessage(e));
      } finally {
        if (context.mounted) exporting.value = false;
      }
    }

    Future<void> editBudgets() async {
      if (d == null || view == null) return;
      if (d.setupNeeded) {
        toast.info('Finance setup needed', setupNeededNotice);
        return;
      }
      await showAppSheet<void>(
        context,
        title: 'Monthly budgets',
        subtitle: 'Leave blank for no limit',
        scroll: false,
        builder: (_) => BudgetsSheet(
          limits: d.budgets,
          spent: view.s.expenseByCategory,
          periodLabel: rangeLabel(range),
          onSave: (changes) async {
            try {
              await saveBudgets(changes);
              haptics.successPattern();
              toast.success('Budgets saved');
              return true;
            } catch (e, st) {
              if (e is! FinanceSetupNeeded) captureException(e, stack: st);
              toast.error('Could not save budgets', errorMessage(e));
              return false;
            }
          },
        ),
      );
    }

    final Widget body;
    if (view == null) {
      body = q.error != null ? ErrorState(error: q.error, onRetry: q.refetch) : const SkeletonList(count: 5, lines: 3);
    } else {
      body = FinanceOverviewBody(
        data: d!,
        view: view,
        range: range,
        onBudgets: editBudgets,
        // Payments is a shell tab (go); the finance screens stack on top of this one (push).
        onOpen: (path) => path == '/admin/payments' ? context.go(path) : context.push(path),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Finance', actions: [
        if (view != null)
          exporting.value
              ? const Padding(padding: EdgeInsets.all(Spacing.md), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2)))
              : IconButton(tooltip: 'Export P&L and ledger (CSV)', onPressed: export, icon: Icon(LucideIcons.download, size: 20, color: c.foreground)),
      ]),
      body: AppScreen(
        onRefresh: q.refresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            FinancePeriodBar(period: period, today: today, onChanged: (p) => financePeriod.value = p),
            body,
          ],
        ),
      ),
    );
  }
}

/// The overview below the period bar (public so layout tests can pump it with fixture data).
class FinanceOverviewBody extends ConsumerWidget {
  final FinanceData data;
  final FinanceView view;
  final DateRange range;
  final VoidCallback? onBudgets;
  final ValueChanged<String>? onOpen;
  const FinanceOverviewBody({super.key, required this.data, required this.view, required this.range, this.onBudgets, this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tints = financeTints(ref.watch(isDarkProvider));
    final s = view.s, p = view.previous;
    final vs = comparisonLabel(range);
    String? change(int now, int before) {
      final l = changeLabel(pctChange(now, before));
      return l == null ? null : '$l $vs';
    }

    final margin = s.margin;
    final netTint = s.net >= 0 ? tints.income : tints.expense;
    final hasFlow = s.cashIn + s.onlineIn + s.cashOut + s.onlineOut > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (data.setupNeeded) const FinanceSetupNotice(),
        StatGrid(
          children: [
            StatTile(label: 'Total income', value: formatRupees(s.totalIncome), icon: Icon(LucideIcons.trendingUp, size: 20, color: tints.income), color: tints.income, sub: change(s.totalIncome, p.totalIncome)),
            StatTile(label: 'Expenses', value: formatRupees(s.expenses), icon: Icon(LucideIcons.trendingDown, size: 20, color: tints.expense), color: tints.expense, sub: change(s.expenses, p.expenses)),
            StatTile(
              label: s.net >= 0 ? 'Net profit' : 'Net loss',
              value: formatRupees(s.net.abs()),
              icon: Icon(LucideIcons.piggyBank, size: 20, color: netTint),
              color: netTint,
              sub: margin == null ? change(s.net, p.net) : 'Margin ${margin.toStringAsFixed(margin.abs() < 10 ? 1 : 0)}%',
            ),
            StatTile(label: 'Fee income', value: formatRupees(s.feeIncome), icon: Icon(LucideIcons.graduationCap, size: 20, color: c.primary), sub: '${s.feeCount} payment${s.feeCount == 1 ? '' : 's'}'),
            StatTile(
              label: 'Other income',
              value: formatRupees(s.otherIncome),
              icon: Icon(LucideIcons.circlePlus, size: 20, color: Palette.indigo[500]),
              color: Palette.indigo[500],
              sub: '${s.otherCount} entr${s.otherCount == 1 ? 'y' : 'ies'}',
              onTap: onOpen == null ? null : () => onOpen!('/admin/finance/income'),
            ),
            StatTile(
              label: 'Pending fees',
              value: formatRupees(data.pendingAmount),
              icon: Icon(LucideIcons.hourglass, size: 20, color: Palette.amber[600]),
              color: Palette.amber[600],
              sub: '${data.pendingCount} pending payment${data.pendingCount == 1 ? '' : 's'}',
              onTap: onOpen == null ? null : () => onOpen!('/admin/payments'),
            ),
          ],
        ),
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            AppButton(title: 'Expenses', variant: ButtonVariant.outline, size: ButtonSize.sm, icon: Icon(LucideIcons.wallet, size: 16, color: c.foreground), onPressed: onOpen == null ? null : () => onOpen!('/admin/finance/expenses')),
            AppButton(title: 'Other income', variant: ButtonVariant.outline, size: ButtonSize.sm, icon: Icon(LucideIcons.banknote, size: 16, color: c.foreground), onPressed: onOpen == null ? null : () => onOpen!('/admin/finance/income')),
            AppButton(title: 'Budgets', variant: ButtonVariant.outline, size: ButtonSize.sm, icon: Icon(LucideIcons.target, size: 16, color: c.foreground), onPressed: onBudgets),
          ],
        ),
        if (hasFlow)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(title: 'Cash vs online'),
                _SplitBar(cash: s.cashIn, online: s.onlineIn),
                KeyValue(label: 'Received in cash', value: formatRupees(s.cashIn)),
                KeyValue(label: 'Received online (UPI / GPay / bank)', value: formatRupees(s.onlineIn)),
                KeyValue(label: 'Paid out in cash', value: formatRupees(s.cashOut)),
                KeyValue(label: 'Paid out online', value: formatRupees(s.onlineOut)),
                KeyValue(label: 'Net cash in hand', value: formatRupees(s.netCash), valueTone: s.netCash >= 0 ? TextTone.success : TextTone.destructive),
              ],
            ),
          ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CardHeader(title: 'Income vs expenses', subtitle: 'Last 12 months'),
              FinanceBarChart(buckets: view.months),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(
                title: 'Expenses by category',
                subtitle: data.budgets.isEmpty ? null : 'Budget scaled to this period',
                right: onBudgets == null ? null : AppButton(title: 'Budgets', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: onBudgets),
              ),
              if (view.budgets.isEmpty)
                const AppText('No expenses in this period.', variant: TextVariant.small, tone: TextTone.muted)
              else
                BudgetBars(lines: view.budgets),
            ],
          ),
        ),
        if (view.top.isNotEmpty)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(title: 'Top expenses'),
                for (final e in view.top) FinanceTxnRow(key: ValueKey(e.id), txn: FinanceTxn.of(e)),
              ],
            ),
          ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(title: 'Recent transactions', subtitle: '${view.ledger.length} in ${rangeLabel(range)}'),
              if (view.ledger.isEmpty)
                const AppText('Nothing received or spent in this period yet.', variant: TextVariant.small, tone: TextTone.muted)
              else
                for (final t in view.ledger.take(10)) FinanceTxnRow(key: ValueKey(t.id), txn: t),
              if (view.ledger.length > 10)
                const Padding(
                  padding: EdgeInsets.only(top: Spacing.sm),
                  child: AppText('Export (top right) for the full ledger.', variant: TextVariant.caption, tone: TextTone.muted),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Cash share of money received, as one two-tone bar.
class _SplitBar extends ConsumerWidget {
  final int cash, online;
  const _SplitBar({required this.cash, required this.online});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final total = cash + online;
    if (total == 0) return const SizedBox.shrink();
    final pct = (cash * 100 / total).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Container(
            height: 8,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(4)),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(widthFactor: cash / total, child: Container(color: Palette.amber[500])),
          ),
          AppText('$pct% cash · ${100 - pct}% online', variant: TextVariant.caption, tone: TextTone.muted),
        ],
      ),
    );
  }
}
