import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/admin_scope.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart' show getTodayIST, monthNames;
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/share.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'payments/expense_sheet.dart';
import 'payments/finance_math.dart';
import 'payments/finance_widgets.dart';
import 'payments/payments_common.dart';

const _setupNotice =
    'Expenses, other income and budgets start working once the finance migration (20260929_finance.sql) is applied. Fee income already comes from payments.';

List<JsonRow> _rows(Object? v) => v is List ? [for (final r in v) Map<String, dynamic>.from(r as Map)] : const [];

/// Raw rows for one period (JSON-safe so useAsyncData can disk-cache them). Every query selects only the columns the
/// cockpit reads and pages with range(); the finance tables come back null while their migration is not applied.
Future<Map<String, dynamic>> _fetchFinance(DateRange range, String today) async {
  final (from, to) = istUtcBounds(range);
  final years = [
    for (final m in {...monthsTouching(range), ...lastSixMonths(today)}) m.$1,
  ];
  Future<Object?> optional(Future<Object?> f) async {
    try {
      return await f;
    } catch (e) {
      if (isMissingSchema(e)) return null;
      rethrow;
    }
  }

  final res = await Future.wait<Object?>([
    // Cash basis (web fetchFinance): paid fees dated by paid_at, else created_at, inside the period.
    fetchAllRows(
      () => supabase
          .from('payments')
          .select('id, student_id, amount, status, payment_method, paid_at, created_at')
          .eq('status', 'paid')
          .or('and(paid_at.gte."$from",paid_at.lt."$to"),and(paid_at.is.null,created_at.gte."$from",created_at.lt."$to")')
          .order('id'),
    ),
    fetchAllRows(
      () => supabase
          .from('payments')
          .select('id, student_id, amount, status, month, year, due_date, proof_url, transaction_id, created_at')
          .eq('status', 'pending')
          .order('id'),
    ),
    // Fee-month basis for expected vs collected (period months + the 6-month chart).
    fetchAllRows(
      () => supabase
          .from('payments')
          .select('student_id, amount, month, year, waived_at, created_at')
          .eq('status', 'paid')
          .gte('year', years.reduce((a, b) => a < b ? a : b))
          .lte('year', years.reduce((a, b) => a > b ? a : b))
          .order('id'),
    ),
    fetchAllRows(() => supabase.from('profiles').select('id, full_name, email, created_at').eq('role', 'student').eq('is_active', true).order('id')),
    optional(fetchAllRows(() => supabase.from('expenses').select(expenseColumns).gte('expense_date', range.start).lte('expense_date', range.end).order('id'))),
    optional(fetchAllRows(() => supabase.from('other_income').select(incomeColumns).gte('income_date', range.start).lte('income_date', range.end).order('id'))),
    optional(supabase.from('expense_budgets').select('category, monthly_limit')),
  ]);
  final fees = res[0] as List<JsonRow>;
  final students = res[3] as List<JsonRow>;
  String nameOf(JsonRow p) => '${p['full_name'] ?? ''}'.trim().isNotEmpty ? '${p['full_name']}'.trim() : '${p['email'] ?? 'Student'}';
  final names = {for (final s in students) '${s['id']}': nameOf(s)};
  // Fee payers who are no longer active: look their names up 200 ids at a time.
  final missing = {for (final f in fees) '${f['student_id']}'}.where((id) => id.isNotEmpty && !names.containsKey(id)).toList();
  for (var i = 0; i < missing.length; i += 200) {
    final rows = await supabase
        .from('profiles')
        .select('id, full_name, email')
        .inFilter('id', missing.sublist(i, i + 200 > missing.length ? missing.length : i + 200));
    for (final p in rows) {
      names['${p['id']}'] = nameOf(p);
    }
  }
  final budgets = res[6] as List?;
  return {
    // Which period these rows are for: a period switch must never paint the previous period's numbers.
    'range': _rangeKey(range),
    'fees': fees,
    'pending': res[1],
    'window': res[2],
    'students': [
      for (final s in students) {'id': s['id'], 'created_at': s['created_at']},
    ],
    'names': names,
    'expenses': res[4],
    'income': res[5],
    'budgets': budgets == null ? null : {for (final b in budgets) '${(b as Map)['category']}': (b['monthly_limit'] as num).toInt()},
  };
}

String _rangeKey(DateRange r) => '${r.start}_${r.end}';

typedef _Parsed = ({List<FeeIncome> fees, List<FinanceEntry> entries, Map<String, String> names, Map<String, int> budgets, bool setupNeeded});

_Parsed _parse(Map<String, dynamic> raw) => (
  fees: [for (final r in _rows(raw['fees'])) ?feeFromPayment(r)],
  entries: [
    for (final r in _rows(raw['expenses'])) FinanceEntry.fromRow('expense', r),
    for (final r in _rows(raw['income'])) FinanceEntry.fromRow('income', r),
  ],
  names: {for (final e in ((raw['names'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
  budgets: {for (final e in ((raw['budgets'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt()},
  setupNeeded: raw['expenses'] == null || raw['income'] == null || raw['budgets'] == null,
);

class _View {
  final String key;
  final FinanceSummary s;
  final List<BudgetLine> budgetLines;
  final Map<String, int> budgets;
  final List<FinanceTxn> top, recent, entries;
  final int ledgerCount, awaitingAmount, awaitingCount, expected, collectedForMonths, feeMonthCount, unpaidThisMonth;
  final List<AgeBucket> ageing;
  final List<FeeMonth> chart;
  final bool setupNeeded;
  const _View({
    required this.key,
    required this.s,
    required this.budgetLines,
    required this.budgets,
    required this.top,
    required this.recent,
    required this.entries,
    required this.ledgerCount,
    required this.awaitingAmount,
    required this.awaitingCount,
    required this.unpaidThisMonth,
    required this.expected,
    required this.collectedForMonths,
    required this.feeMonthCount,
    required this.ageing,
    required this.chart,
    required this.setupNeeded,
  });
  int get total => s.feeIncome + s.otherIncome;
  int get net => total - s.expenses;
}

/// Every aggregation for the screen in one pass; runs on a background isolate for big centres.
_View _buildView(Map<String, dynamic> raw, DateRange r, String today) {
  final p = _parse(raw);
  final s = summarizeFinance(p.fees, p.entries, r);
  final ledger = mergedLedger(p.fees, p.entries, r, p.names);
  final pending = _rows(raw['pending']);
  final students = _rows(raw['students']);
  final window = _rows(raw['window']);
  final periodMonths = monthsTouching(r);
  final period = feeMonths(periodMonths, students, window);
  // The verification queue: pending fees the family backed with a screenshot or a UTR.
  final awaiting = [
    for (final x in pending)
      if ('${x['proof_url'] ?? ''}'.isNotEmpty || '${x['transaction_id'] ?? ''}'.isNotEmpty) x,
  ];
  final chart = feeMonths(lastSixMonths(today), students, window);
  final thisMonth = chart.isEmpty ? null : chart.last;
  return _View(
    key: _rangeKey(r),
    s: s,
    budgetLines: budgetLines(s.byCategory, p.budgets, r),
    budgets: p.budgets,
    top: [for (final e in (p.entries.where((e) => e.kind == 'expense' && inRange(r, e.date)).toList()..sort((a, b) => b.amount - a.amount)).take(5)) txnOf(e)],
    recent: ledger.take(10).toList(),
    entries: [
      for (final t in ledger)
        if (t.entry != null) t,
    ],
    ledgerCount: ledger.length,
    awaitingAmount: awaiting.fold(0, (sum, x) => sum + ((x['amount'] as num?)?.toInt() ?? 0)),
    awaitingCount: awaiting.length,
    unpaidThisMonth: thisMonth == null ? 0 : (thisMonth.expected - thisMonth.collected).clamp(0, 1 << 40),
    expected: period.fold(0, (sum, m) => sum + m.expected),
    collectedForMonths: period.fold(0, (sum, m) => sum + m.collected),
    feeMonthCount: periodMonths.length,
    ageing: ageOverdue(pending, today),
    chart: chart,
    setupNeeded: p.setupNeeded,
  );
}

int _rawSize(Map<String, dynamic> raw) => ['fees', 'pending', 'window', 'students', 'expenses', 'income'].fold(0, (n, k) => n + _rows(raw[k]).length * 120);

// Top-level so the isolate closures capture only their arguments, never the widget's build context.
Future<_View> _viewAsync(Map<String, dynamic> raw, DateRange r, String today) => runHeavy(() => _buildView(raw, r, today), size: _rawSize(raw));

Future<String> _csvAsync(Map<String, dynamic> raw, DateRange r) => runHeavy(() {
  final p = _parse(raw);
  return financeCsv(r, p.fees, p.entries, p.names, p.budgets);
}, size: _rawSize(raw));

/// Admin Finance cockpit (web `app/admin/finance/page.tsx` + collection rate, expected fees, overdue ageing and a
/// 6-month collected-vs-expected chart).
class AdminFinanceScreen extends HookConsumerWidget {
  const AdminFinanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final scope = ref.watch(adminScopeProvider);
    final layout = useLayout();
    final today = useMemoized(getTodayIST);
    final kind = useState(PeriodKind.thisMonth);
    final custom = useState<DateRange?>(null);
    final range = resolvePeriod(kind.value, today, custom.value);

    final data = useAsyncData<Map<String, dynamic>>(
      () => _fetchFinance(range, today),
      cacheKey: 'admin-finance:${range.start}_${range.end}',
      keys: [range.start, range.end],
      decode: (j) => Map<String, dynamic>.from(j as Map),
      encode: (v) => v,
    );
    // Rows for another period (the frame before useAsyncData swaps keys) are never shown under this period's label.
    final raw = data.data != null && (data.data!['range'] ?? _rangeKey(range)) == _rangeKey(range)
        ? data.data
        : null; // pre-tag caches: trust the per-range cache key
    final viewFuture = useMemoized(() => raw == null ? null : _viewAsync(raw, range, today), [raw, range]);
    final viewSnap = useFuture(viewFuture);
    final view = raw != null && viewSnap.data?.key == _rangeKey(range) ? viewSnap.data : null;
    final exporting = useState(false);
    final entries = useWindowed(view?.entries ?? const <FinanceTxn>[]);

    Future<void> exportCsv() async {
      if (raw == null) return;
      exporting.value = true;
      try {
        final csv = await _csvAsync(raw, range);
        final shared = await shareTextFile(csv, 'svr-finance-${range.start}-to-${range.end}.csv', 'text/csv');
        if (shared) {
          haptics.successPattern();
          toast.success('Finance report ready', rangeLabel(range));
        }
      } catch (e) {
        toast.error('Could not export finance report', errorMessage(e));
      } finally {
        if (context.mounted) exporting.value = false;
      }
    }

    Future<bool> saveBudgets(Map<String, int?> changes) async {
      final set = [
        for (final e in changes.entries)
          if (e.value != null) {'category': e.key, 'monthly_limit': e.value},
      ];
      final cleared = [
        for (final e in changes.entries)
          if (e.value == null) e.key,
      ];
      try {
        if (set.isNotEmpty) await supabase.from('expense_budgets').upsert(set);
        if (cleared.isNotEmpty) await supabase.from('expense_budgets').delete().inFilter('category', cleared);
        haptics.successPattern();
        toast.success('Budgets saved');
        await data.refetch();
        return true;
      } catch (e) {
        toast.error('Could not save budgets', isMissingSchema(e) ? 'Apply the finance migration first' : errorMessage(e));
        return false;
      }
    }

    void openBudgets() {
      final v = view;
      if (v == null) return;
      if (v.setupNeeded) {
        toast.info('Finance setup needed', _setupNotice);
        return;
      }
      showBudgetsSheet(context, limits: v.budgets, spent: v.s.byCategory, periodLabel: rangeLabel(range), onSave: saveBudgets);
    }

    /// Push (not go): Back returns to this cockpit instead of wiping the stack.
    void openPayments([String query = '']) {
      haptics.lightClick();
      context.push('/admin/payments$query');
    }

    Future<void> openEntry(String kind, [FinanceEntry? editing]) async {
      if (view?.setupNeeded == true) {
        toast.info('Finance setup needed', _setupNotice);
        return;
      }
      final saved = await showFinanceEntrySheet(context, kind: kind, editing: editing);
      if (saved == true) await data.refetch();
    }

    final canPayments = adminCanOpen(scope, '/admin/payments');

    Widget card(String title, List<Widget> children, {String? subtitle, Widget? right}) => AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          CardHeader(title: title, subtitle: subtitle, right: right),
          ...children,
        ],
      ),
    );

    Widget kv(String label, int value, {Color? color, bool bold = false}) => Row(
      spacing: Spacing.sm,
      children: [
        Expanded(
          child: AppText(label, variant: TextVariant.small, tone: bold ? TextTone.defaultTone : TextTone.muted, fontWeight: bold ? FontWeight.w600 : null),
        ),
        AppText(rupees(value), variant: TextVariant.small, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: color, style: tabularStyle),
      ],
    );

    List<Widget> content(_View v) {
      final s = v.s;
      final margin = v.total > 0 ? v.net * 100 / v.total : null;
      final rate = v.expected > 0 ? v.collectedForMonths * 100 / v.expected : null;
      final rateColor = rate == null
          ? c.mutedForeground
          : rate >= 90
          ? Palette.emerald[600]!
          : rate >= 70
          ? Palette.amber[600]!
          : Palette.rose[600]!;
      final monthsLabel = v.feeMonthCount == 1 ? '${monthNames[int.parse(range.start.substring(5, 7)) - 1]} fees' : '${v.feeMonthCount} fee months';
      final inTotal = s.cashIn + s.onlineIn;

      final stats = StatGrid(
        children: [
          StatTile(
            label: 'Collected',
            value: rupees(s.feeIncome),
            sub: '${s.feeCount} payment${s.feeCount == 1 ? '' : 's'}',
            color: Palette.emerald[600],
            icon: Icon(LucideIcons.graduationCap, size: 20, color: Palette.emerald[600]),
          ),
          StatTile(
            label: 'Expected',
            value: rupees(v.expected),
            sub: monthsLabel,
            icon: Icon(LucideIcons.target, size: 20, color: c.primary),
          ),
          StatTile(
            label: 'Collection rate',
            value: rate == null ? '—' : '${rate.toStringAsFixed(rate < 10 ? 1 : 0)}%',
            sub: '${rupees(v.collectedForMonths)} of ${rupees(v.expected)}',
            color: rateColor,
            icon: Icon(LucideIcons.gauge, size: 20, color: rateColor),
          ),
          StatTile(
            label: 'Unpaid this month',
            value: rupees(v.unpaidThisMonth),
            sub: '${monthNames[int.parse(today.substring(5, 7)) - 1]} fees not yet in',
            color: v.unpaidThisMonth > 0 ? Palette.rose[600] : Palette.emerald[600],
            icon: Icon(LucideIcons.circleAlert, size: 20, color: v.unpaidThisMonth > 0 ? Palette.rose[600] : Palette.emerald[600]),
            onTap: canPayments ? () => openPayments('?ledger=dues') : null,
          ),
          StatTile(
            label: 'Awaiting verification',
            value: '${v.awaitingCount}',
            sub: v.awaitingCount == 0 ? 'Nothing to check' : '${rupees(v.awaitingAmount)} to verify',
            color: Palette.amber[600],
            icon: Icon(LucideIcons.hourglass, size: 20, color: Palette.amber[600]),
            onTap: canPayments ? () => openPayments('?status=verify') : null,
          ),
          StatTile(
            label: 'Expenses',
            value: rupees(s.expenses),
            sub: v.setupNeeded ? 'Not set up' : '${s.expenseCount} entr${s.expenseCount == 1 ? 'y' : 'ies'}',
            color: Palette.rose[600],
            icon: Icon(LucideIcons.trendingDown, size: 20, color: Palette.rose[600]),
            onTap: () => openEntry('expense'),
          ),
          StatTile(
            label: 'Other income',
            value: rupees(s.otherIncome),
            sub: '${s.otherCount} entr${s.otherCount == 1 ? 'y' : 'ies'}',
            color: Palette.indigo[500],
            icon: Icon(LucideIcons.circlePlus, size: 20, color: Palette.indigo[500]),
            onTap: () => openEntry('income'),
          ),
          StatTile(
            label: v.net >= 0 ? 'Net profit' : 'Net loss',
            value: rupees(v.net.abs()),
            sub: 'Income ${rupees(v.total)}${margin == null ? '' : ' · margin ${margin.toStringAsFixed(margin.abs() < 10 ? 1 : 0)}%'}',
            color: v.net >= 0 ? Palette.emerald[600] : Palette.rose[600],
            icon: Icon(LucideIcons.piggyBank, size: 20, color: v.net >= 0 ? Palette.emerald[600] : Palette.rose[600]),
          ),
        ],
      );

      final ageing =
          card('Overdue ageing', subtitle: canPayments ? 'Pending fees past their due date · tap a bucket to open them' : 'Pending fees past their due date', [
            if (v.ageing.every((b) => b.count == 0))
              const AppText('No pending fee is past its due date.', variant: TextVariant.small, tone: TextTone.muted)
            else
              AgeingBuckets(buckets: v.ageing, onTap: canPayments ? (b) => openPayments('?age=$b') : null),
          ]);
      final chart = card('Collected vs expected', subtitle: 'Last 6 fee months', [CollectionChart(months: v.chart)]);
      final cash = inTotal + s.cashOut + s.onlineOut > 0
          ? card('Cash vs online', [
              if (inTotal > 0) ...[
                RepaintBoundary(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      height: 8,
                      child: Row(
                        children: [
                          if (s.cashIn > 0)
                            Expanded(
                              flex: s.cashIn,
                              child: ColoredBox(color: Palette.amber[500]!),
                            ),
                          if (s.onlineIn > 0)
                            Expanded(
                              flex: s.onlineIn,
                              child: ColoredBox(color: c.primary),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                AppText(
                  '${(s.cashIn * 100 / inTotal).round()}% cash · ${100 - (s.cashIn * 100 / inTotal).round()}% online',
                  variant: TextVariant.caption,
                  tone: TextTone.muted,
                  style: tabularStyle,
                ),
              ],
              kv('Received in cash', s.cashIn),
              kv('Received online (UPI / GPay / bank)', s.onlineIn),
              kv('Paid out in cash', s.cashOut),
              kv('Paid out online', s.onlineOut),
              kv('Net cash in hand', s.cashIn - s.cashOut, bold: true, color: s.cashIn - s.cashOut >= 0 ? Palette.emerald[600] : Palette.rose[600]),
            ])
          : null;
      final budgets = card(
        'Expenses by category',
        subtitle: v.budgets.isNotEmpty ? 'Budget scaled to this period' : null,
        right: AppButton(title: 'Budgets', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: openBudgets),
        [
          if (v.budgetLines.isEmpty)
            const AppText('No expenses in this period.', variant: TextVariant.small, tone: TextTone.muted)
          else
            for (final l in v.budgetLines)
              () {
                final over = l.budget != null && l.spent > l.budget!;
                final pct = l.budget != null && l.budget! > 0 ? (l.spent * 100 / l.budget!).clamp(0, 100).toDouble() : null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: AppText(categoryLabel(l.category), variant: TextVariant.small, maxLines: 1)),
                        AppText(
                          '${rupees(l.spent)}${l.budget != null ? ' / ${rupees(l.budget!)}' : ''}',
                          variant: TextVariant.small,
                          fontWeight: FontWeight.w600,
                          color: over ? Palette.rose[600] : null,
                          style: tabularStyle,
                        ),
                      ],
                    ),
                    if (pct != null)
                      Semantics(
                        label: '${categoryLabel(l.category)} budget used ${pct.round()}%',
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: pct / 100,
                            minHeight: 6,
                            backgroundColor: c.muted,
                            color: over
                                ? Palette.rose[500]
                                : pct > 80
                                ? Palette.amber[500]
                                : Palette.emerald[500],
                          ),
                        ),
                      ),
                  ],
                );
              }(),
        ],
      );
      FinanceTxnRow row(FinanceTxn t) => FinanceTxnRow(key: ValueKey(t.id), txn: t, onTap: t.entry == null ? null : () => openEntry(t.entry!.kind, t.entry));
      final top = v.top.isEmpty ? null : card('Top expenses', [for (final t in v.top) row(t)]);
      final book = card(
        'Expenses & other income',
        subtitle: v.setupNeeded ? 'Needs the finance migration' : '${v.entries.length} in ${rangeLabel(range)} · tap one to edit',
        [
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppButton(
                title: 'Add expense',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: () => openEntry('expense'),
                icon: Icon(LucideIcons.arrowUpRight, size: 15, color: Palette.rose[600]),
              ),
              AppButton(
                title: 'Add income',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: () => openEntry('income'),
                icon: Icon(LucideIcons.arrowDownLeft, size: 15, color: Palette.emerald[600]),
              ),
            ],
          ),
          if (v.entries.isEmpty)
            EmptyState(
              title: 'No expenses or other income in this period',
              description: 'Add rent, salaries, bills or admission fees to see your real profit.',
              action: v.setupNeeded ? null : () => openEntry('expense'),
              actionLabel: 'Add expense',
            )
          else ...[
            for (final t in entries.visible) row(t),
            ShowMore(remaining: entries.remaining, pageSize: entries.pageSize, onTap: entries.showMore),
          ],
        ],
      );
      final recent = card('Recent transactions', subtitle: '${v.ledgerCount} in ${rangeLabel(range)}', [
        if (v.recent.isEmpty)
          EmptyState(
            title: 'Nothing received or spent in this period yet',
            description: 'Try a longer period.',
            action: () => kind.value = PeriodKind.thisFy,
            actionLabel: 'Show this FY',
          )
        else
          for (final t in v.recent) row(t),
        if (v.ledgerCount > 10) const AppText('Export (top right) for the full ledger.', variant: TextVariant.caption, tone: TextTone.muted),
      ]);

      final left = [ageing, chart, ?cash];
      final right = [book, budgets, ?top, recent];
      return [
        if (v.setupNeeded)
          SummaryBox(
            color: c.muted,
            borderColor: c.border,
            children: [
              const AppText('Expenses not set up', variant: TextVariant.small, fontWeight: FontWeight.w700),
              const AppText(_setupNotice, variant: TextVariant.caption, tone: TextTone.muted),
            ],
          ),
        stats,
        if (layout.isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.md,
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: left),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: right),
              ),
            ],
          )
        else ...[
          ...left,
          ...right,
        ],
      ];
    }

    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final maxWidth = layout.isWide ? 1200.0 : (layout.contentMaxWidth ?? double.infinity);

    return Scaffold(
      appBar: stackAppBar(
        context,
        ref,
        'Finance',
        actions: [
          AppIconButton(
            label: 'Export P&L and ledger (CSV)',
            variant: ButtonVariant.ghost,
            onPressed: raw == null || exporting.value ? null : exportCsv,
            icon: Icon(LucideIcons.download, size: 20, color: raw == null ? c.mutedForeground : c.foreground),
          ),
        ],
      ),
      backgroundColor: c.background,
      body: RefreshIndicator(
        onRefresh: data.refresh,
        color: c.primary,
        backgroundColor: c.card,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + safeBottom),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  const AppText('Income vs expenses, collections, budgets and the cashbook', variant: TextVariant.small, tone: TextTone.muted),
                  FinancePeriodBar(
                    kind: kind.value,
                    range: range,
                    today: today,
                    onChange: (k, r) {
                      kind.value = k;
                      custom.value = r;
                    },
                  ),
                  if (view != null)
                    ...content(view)
                  else if (data.error != null && raw == null)
                    ErrorState(error: data.error, onRetry: data.refetch)
                  else ...[
                    const StatGrid(children: [SkeletonCard(lines: 2), SkeletonCard(lines: 2), SkeletonCard(lines: 2), SkeletonCard(lines: 2)]),
                    const SkeletonList(count: 4),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
