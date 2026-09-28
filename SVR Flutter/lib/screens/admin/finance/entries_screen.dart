import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_debounced.dart';
import '../../../hooks/use_layout.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatRupees, getTodayIST;
import '../../../lib/device_profile.dart';
import '../../../lib/file_validation.dart' show PickedFile;
import '../../../lib/finance.dart';
import '../../../lib/haptics.dart';
import '../../../lib/monitoring.dart';
import '../../../lib/upload.dart' show UploadCancelledError, UploadEntityType, uploadFile;
import '../../../shell/role_shell.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'finance_data.dart';
import 'finance_widgets.dart';

/// Admin expenses (`/admin/finance/expenses`).
class ExpensesScreen extends StatelessWidget {
  const ExpensesScreen({super.key});
  @override
  Widget build(BuildContext context) => const FinanceEntriesScreen(kind: EntryKind.expense);
}

/// Admin other income: admission fees, material sales, … (`/admin/finance/income`).
class OtherIncomeScreen extends StatelessWidget {
  const OtherIncomeScreen({super.key});
  @override
  Widget build(BuildContext context) => const FinanceEntriesScreen(kind: EntryKind.income);
}

typedef _Rows = ({List<FinanceEntry> rows, bool setupNeeded});

/// List + filters + add/edit/delete for one finance table.
class FinanceEntriesScreen extends HookConsumerWidget {
  final EntryKind kind;
  const FinanceEntriesScreen({super.key, required this.kind});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final layout = useLayout();
    final listCacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));
    final isExpense = kind == EntryKind.expense;
    final noun = isExpense ? 'expense' : 'income';
    final period = useValueListenable(financePeriod);
    final today = getTodayIST();
    final range = resolvePeriod(period.kind, today, period.custom);

    final q = useAsyncData<_Rows>(
      () async {
        final rows = await fetchEntries(kind, range);
        return (rows: rows ?? const <FinanceEntry>[], setupNeeded: rows == null);
      },
      cacheKey: 'admin:finance:${kind.table}:${range.key}',
      keys: [range.key],
      decode: (j) {
        final m = Map<String, dynamic>.from(j as Map);
        return (rows: [for (final r in m['rows'] as List) FinanceEntry.fromJson(kind, Map<String, dynamic>.from(r as Map))], setupNeeded: m['setupNeeded'] == true);
      },
      encode: (v) => {'rows': [for (final e in v.rows) e.toJson()], 'setupNeeded': v.setupNeeded},
    );
    final tutorsQ = useAsyncData<List<TutorOption>>(fetchTutors, cacheKey: 'admin:finance:tutors', enabled: isExpense, decode: decodeTutors, encode: encodeTutors);
    final tutors = tutorsQ.data ?? const <TutorOption>[];
    final tutorNames = useMemoized(() => {for (final t in tutors) t.id: t.name}, [tutorsQ.data]);

    final category = useState<String?>(null);
    final method = useState<String?>(null);
    final searchCtl = useTextEditingController();
    final search = useDebouncedText(searchCtl).trim().toLowerCase();
    final repeating = useState(false);

    final rows = q.data?.rows ?? const <FinanceEntry>[];
    final setupNeeded = q.data?.setupNeeded ?? false;
    final filtered = useMemoized(() {
      return rows.where((e) {
        if (category.value != null && e.category != category.value) return false;
        if (method.value != null && e.method != method.value) return false;
        if (search.isEmpty) return true;
        final hay = [e.title, e.paidTo, e.notes, e.referenceNo, financeCategoryLabel(e.category), tutorNames[e.tutorId]].whereType<String>().join(' ').toLowerCase();
        return hay.contains(search);
      }).toList();
    }, [q.data, category.value, method.value, search, tutorNames]);
    final total = filtered.fold<int>(0, (s, e) => s + e.amount);

    bool failed(Object e, StackTrace st, String title) {
      if (e is UploadCancelledError) return false;
      if (e is! FinanceSetupNeeded) captureException(e, stack: st);
      toast.error(title, e is FinanceSetupNeeded ? setupNeededNotice : errorMessage(e));
      haptics.errorPattern();
      return false;
    }

    Future<bool> save(FinanceEntry entry, PickedFile? receipt) async {
      try {
        final url = receipt == null ? entry.receiptUrl : (await uploadFile(receipt, UploadEntityType.paymentProof, subPath: 'expenses')).url;
        await saveEntry(entry, receiptUrl: url);
        haptics.successPattern();
        toast.success(entry.id.isEmpty ? '${isExpense ? 'Expense' : 'Income'} added' : 'Changes saved', '${entry.title.trim()} · ${formatRupees(entry.amount)}');
        await q.refetch();
        return true;
      } catch (e, st) {
        return failed(e, st, 'Could not save $noun');
      }
    }

    Future<bool> remove(FinanceEntry entry) async {
      try {
        await deleteEntry(entry);
        toast.success('Deleted', entry.title);
        await q.refetch();
        return true;
      } catch (e, st) {
        return failed(e, st, 'Could not delete $noun');
      }
    }

    Future<void> openSheet([FinanceEntry? entry]) async {
      if (setupNeeded) {
        toast.info('Finance setup needed', setupNeededNotice);
        return;
      }
      await showAppSheet<void>(
        context,
        title: '${entry == null ? 'Add' : 'Edit'} ${isExpense ? 'expense' : 'other income'}',
        scroll: false,
        builder: (_) => FinanceEntrySheet(
          kind: kind,
          entry: entry,
          today: today,
          tutors: tutors,
          onSave: save,
          onDelete: entry == null ? null : () => remove(entry),
        ),
      );
    }

    Future<void> repeatRecurring() async {
      if (repeating.value) return;
      repeating.value = true;
      try {
        final month = monthRangeOf(today);
        final recent = await fetchEntries(EntryKind.expense, DateRange(previousRange(month).start, month.end));
        if (recent == null) throw FinanceSetupNeeded();
        final copies = recurringCopies(recent, today);
        if (!context.mounted) return;
        if (copies.isEmpty) {
          toast.info('Nothing to repeat', "Last month's recurring expenses are already in ${rangeLabel(month)}.");
          return;
        }
        final sum = copies.fold<int>(0, (s, e) => s + e.amount);
        final names = copies.take(4).map((e) => e.title).join(', ') + (copies.length > 4 ? ' and ${copies.length - 4} more' : '');
        final ok = await confirm(context, 'Add ${copies.length} recurring expense${copies.length == 1 ? '' : 's'} (${formatRupees(sum)}) to ${rangeLabel(month)}?\n\n$names', title: "Repeat last month's recurring", confirmLabel: 'Add');
        if (!ok) return;
        await insertEntries(copies);
        haptics.successPattern();
        toast.success('Added ${copies.length} recurring expense${copies.length == 1 ? '' : 's'}', formatRupees(sum));
        // Show where they landed.
        if (!resolvePeriod(period.kind, today, period.custom).contains(copies.first.date)) financePeriod.value = (kind: PeriodKind.thisMonth, custom: null);
        await q.refetch();
      } catch (e, st) {
        failed(e, st, 'Could not repeat expenses');
      } finally {
        if (context.mounted) repeating.value = false;
      }
    }

    final hpad = math.max(layout.gutter, (layout.width - (layout.contentMaxWidth ?? layout.width)) / 2);
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    final header = FinanceEntriesHeader(
      kind: kind,
      period: period,
      today: today,
      onPeriod: (p) => financePeriod.value = p,
      category: category.value,
      onCategory: (v) => category.value = v,
      method: method.value,
      onMethod: (v) => method.value = v,
      searchController: searchCtl,
      setupNeeded: setupNeeded,
      count: filtered.length,
      total: total,
      loading: q.loading && q.data == null,
      onAdd: () => openSheet(),
      onRepeat: isExpense ? repeatRecurring : null,
      repeating: repeating.value,
    );

    final Widget? placeholder = q.loading && q.data == null
        ? const SkeletonList(count: 5, lines: 2)
        : q.error != null && q.data == null
            ? ErrorState(error: q.error, onRetry: q.refetch)
            : filtered.isEmpty && !setupNeeded
                ? EmptyState(
                    title: rows.isEmpty ? 'No ${isExpense ? 'expenses' : 'other income'} in this period' : 'No matches',
                    description: rows.isEmpty ? 'Tap "Add ${isExpense ? 'expense' : 'income'}" to record one.' : 'Try another category, method or search.',
                    icon: Icon(isExpense ? LucideIcons.wallet : LucideIcons.banknote, size: 26, color: c.mutedForeground),
                  )
                : null;

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, isExpense ? 'Expenses' : 'Other Income'),
      body: RefreshIndicator(
        onRefresh: q.refresh,
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.md, hpad, Spacing.xxl + safeBottom),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
          addAutomaticKeepAlives: false,
          itemCount: 1 + (placeholder != null ? 1 : filtered.length),
          itemBuilder: (context, i) {
            if (i == 0) return Padding(padding: const EdgeInsets.only(bottom: Spacing.md), child: header);
            if (placeholder != null) return placeholder;
            final e = filtered[i - 1];
            return Padding(
              key: ValueKey(e.id),
              padding: const EdgeInsets.only(bottom: Spacing.sm),
              child: FinanceTxnRow(txn: FinanceTxn.of(e), framed: true, tutorNames: tutorNames, onTap: () => openSheet(e)),
            );
          },
        ),
      ),
    );
  }
}

/// Filters, totals and actions above the list (public so layout tests can pump it).
class FinanceEntriesHeader extends ConsumerWidget {
  final EntryKind kind;
  final FinancePeriod period;
  final String today;
  final ValueChanged<FinancePeriod> onPeriod;
  final String? category, method;
  final ValueChanged<String?> onCategory, onMethod;
  final TextEditingController searchController;
  final bool setupNeeded, loading, repeating;
  final int count, total;
  final VoidCallback onAdd;
  final VoidCallback? onRepeat;

  const FinanceEntriesHeader({
    super.key,
    required this.kind,
    required this.period,
    required this.today,
    required this.onPeriod,
    required this.category,
    required this.onCategory,
    required this.method,
    required this.onMethod,
    required this.searchController,
    required this.setupNeeded,
    required this.count,
    required this.total,
    required this.onAdd,
    this.onRepeat,
    this.loading = false,
    this.repeating = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tints = financeTints(ref.watch(isDarkProvider));
    final isExpense = kind == EntryKind.expense;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        FinancePeriodBar(period: period, today: today, onChanged: onPeriod),
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppSelect<String?>(
                value: category,
                placeholder: 'All categories',
                options: [const SelectOption(value: null, label: 'All categories'), for (final k in kind.categories) SelectOption(value: k, label: financeCategoryLabel(k))],
                onChanged: onCategory,
              ),
            ),
            Expanded(
              child: AppSelect<String?>(
                value: method,
                placeholder: 'All methods',
                options: [const SelectOption(value: null, label: 'All methods'), for (final m in financeMethods) SelectOption(value: m, label: financeMethodLabel(m))],
                onChanged: onMethod,
              ),
            ),
          ],
        ),
        AppInput(
          controller: searchController,
          placeholder: isExpense ? 'Search title, paid to, notes…' : 'Search title, notes…',
          left: Icon(LucideIcons.search, size: 16, color: c.mutedForeground),
          textInputAction: TextInputAction.search,
        ),
        if (setupNeeded) const FinanceSetupNotice(),
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            AppButton(title: isExpense ? 'Add expense' : 'Add income', size: ButtonSize.sm, icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white), onPressed: setupNeeded ? null : onAdd),
            if (onRepeat != null)
              AppButton(
                title: "Repeat last month's recurring",
                variant: ButtonVariant.outline,
                size: ButtonSize.sm,
                loading: repeating,
                icon: Icon(LucideIcons.repeat, size: 16, color: c.foreground),
                onPressed: setupNeeded ? null : onRepeat,
              ),
          ],
        ),
        if (!loading && !setupNeeded)
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText('$count entr${count == 1 ? 'y' : 'ies'}', variant: TextVariant.small, tone: TextTone.muted)),
              AppText(formatRupees(total, decimals: total % 100 != 0), variant: TextVariant.label, fontWeight: FontWeight.w700, color: isExpense ? tints.expense : tints.income),
            ],
          ),
      ],
    );
  }
}
