/// Building blocks shared by the admin Finance screens (public so layout tests can pump them without network).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatDisplayDate, formatRupees;
import '../../../lib/file_validation.dart' show PickedFile;
import '../../../lib/files.dart';
import '../../../lib/finance.dart';
import '../../../lib/haptics.dart';
import '../../../lib/upload.dart' show pickAttachment, resolveStoredFileUrl;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../payments/payments_common.dart' show SheetForm;
import 'finance_data.dart';

// ---------------------------------------------------------------- look

IconData financeCategoryIcon(String category) => switch (category) {
      'salary' => LucideIcons.userRound,
      'rent' => LucideIcons.house,
      'electricity' => LucideIcons.zap,
      'internet' => LucideIcons.wifi,
      'stationery' => LucideIcons.pencil,
      'printing' => LucideIcons.printer,
      'marketing' => LucideIcons.megaphone,
      'maintenance' => LucideIcons.wrench,
      'software' => LucideIcons.laptop,
      'travel' => LucideIcons.car,
      'refreshments' => LucideIcons.coffee,
      'equipment' => LucideIcons.package,
      'tax' => LucideIcons.landmark,
      'admission_fee' => LucideIcons.userPlus,
      'material_sale' => LucideIcons.bookOpen,
      'exam_fee' => LucideIcons.clipboardList,
      'donation' => LucideIcons.heartHandshake,
      'fee' => LucideIcons.graduationCap,
      _ => LucideIcons.ellipsis,
    };

/// Money in / money out tints (lighter shades on dark backgrounds).
({Color income, Color expense}) financeTints(bool dark) =>
    dark ? (income: Palette.emerald[400]!, expense: Palette.rose[400]!) : (income: Palette.emerald[600]!, expense: Palette.rose[600]!);

// ---------------------------------------------------------------- period

/// Period chips + the resolved date range; "Custom" opens the system date-range picker.
class FinancePeriodBar extends ConsumerWidget {
  final FinancePeriod period;
  final String today;
  final ValueChanged<FinancePeriod> onChanged;
  const FinancePeriodBar({super.key, required this.period, required this.today, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final range = resolvePeriod(period.kind, today, period.custom);

    Future<void> pickCustom() async {
      final t = DateTime.parse(today);
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: t,
        initialDateRange: DateTimeRange(start: DateTime.parse(range.start), end: DateTime.parse(range.end.compareTo(today) > 0 ? today : range.end)),
        helpText: 'Select period',
      );
      if (picked == null) return;
      onChanged((kind: PeriodKind.custom, custom: DateRange(formatDateISO(picked.start), formatDateISO(picked.end))));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.xs,
      children: [
        Segmented<PeriodKind>(
          scrollable: true,
          value: period.kind,
          onChanged: (k) {
            haptics.selection();
            if (k == PeriodKind.custom) {
              pickCustom();
            } else if (k != period.kind) {
              onChanged((kind: k, custom: null));
            }
          },
          options: [for (final k in PeriodKind.values) SegmentOption(value: k, label: periodLabels[k]!)],
        ),
        Row(
          spacing: 6,
          children: [
            Icon(LucideIcons.calendarRange, size: 14, color: c.mutedForeground),
            Flexible(child: AppText(rangeLabel(range), variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ],
    );
  }
}

/// "Apply the finance migration" notice: finance tables missing, fee income still live.
class FinanceSetupNotice extends ConsumerWidget {
  const FinanceSetupNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
      decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(LucideIcons.info, size: 16, color: c.mutedForeground)),
          const Expanded(child: AppText(setupNeededNotice, variant: TextVariant.caption, tone: TextTone.muted)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- chart

/// Grouped monthly bars: income (green) beside expenses (red), oldest month on the left.
class FinanceBarChart extends ConsumerWidget {
  final List<MonthBucket> buckets;
  final double height;
  const FinanceBarChart({super.key, required this.buckets, this.height = 180});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tints = financeTints(ref.watch(isDarkProvider));
    final last = buckets.isEmpty ? null : buckets.last;
    Widget legend(Color color, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
            AppText(label, variant: TextVariant.caption, tone: TextTone.muted),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Semantics(
          label: last == null ? 'No data' : 'Income and expenses for the last ${buckets.length} months. ${last.label}: income ${formatRupees(last.income)}, expenses ${formatRupees(last.expense)}.',
          child: RepaintBoundary(
            child: SizedBox(
              height: height,
              width: double.infinity,
              child: CustomPaint(
                painter: _BarsPainter(buckets: buckets, income: tints.income, expense: tints.expense, grid: c.border, label: c.mutedForeground, scaler: MediaQuery.textScalerOf(context)),
              ),
            ),
          ),
        ),
        Wrap(spacing: Spacing.lg, runSpacing: 4, children: [legend(tints.income, 'Income'), legend(tints.expense, 'Expenses')]),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  final List<MonthBucket> buckets;
  final Color income, expense, grid, label;
  final TextScaler scaler;
  const _BarsPainter({required this.buckets, required this.income, required this.expense, required this.grid, required this.label, required this.scaler});

  TextPainter _text(String s) => TextPainter(text: TextSpan(text: s, style: TextStyle(fontSize: 10, color: label)), textDirection: TextDirection.ltr, textScaler: scaler)..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final n = buckets.length;
    if (n == 0) return;
    final maxV = buckets.fold<int>(0, (m, b) => math.max(m, math.max(b.income, b.expense)));
    final axis = _text(maxV == 0 ? '₹0' : formatCompactRupees(maxV));
    final monthH = _text('Sep').height;
    final top = axis.height + 4, bottom = size.height - monthH - 6;
    if (bottom <= top) return;

    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final f in const [0.0, 0.5, 1.0]) {
      final y = bottom - (bottom - top) * f;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    axis.paint(canvas, Offset.zero);

    final slot = size.width / n;
    final barW = math.min(12.0, slot * 0.34);
    final inPaint = Paint()..color = income, outPaint = Paint()..color = expense;
    void bar(double left, int v, Paint p) {
      if (v <= 0 || maxV == 0) return;
      final h = math.max(2.0, (bottom - top) * v / maxV);
      canvas.drawRRect(RRect.fromRectAndCorners(Rect.fromLTWH(left, bottom - h, barW, h), topLeft: const Radius.circular(3), topRight: const Radius.circular(3)), p);
    }

    // Month labels thin out (every 2nd / 3rd month) when large text would make them collide; the newest always shows.
    final labels = [for (final b in buckets) _text(b.label)];
    final widest = labels.fold<double>(0, (m, t) => math.max(m, t.width));
    final step = math.max(1, ((widest + 4) / slot).ceil());
    for (var i = 0; i < n; i++) {
      final cx = slot * (i + 0.5);
      bar(cx - barW - 1, buckets[i].income, inPaint);
      bar(cx + 1, buckets[i].expense, outPaint);
      if ((n - 1 - i) % step == 0) {
        final t = labels[i];
        t.paint(canvas, Offset((cx - t.width / 2).clamp(0, size.width - t.width), bottom + 4));
      }
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.buckets != buckets || old.income != income || old.expense != expense || old.grid != grid || old.label != label || old.scaler != scaler;
}

// ---------------------------------------------------------------- budgets

/// Spend per category against its budget (scaled to the period); categories without a budget bar against the top spender.
class BudgetBars extends ConsumerWidget {
  final List<BudgetLine> lines;
  const BudgetBars({super.key, required this.lines});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tints = financeTints(ref.watch(isDarkProvider));
    final top = lines.fold<int>(0, (m, l) => math.max(m, l.spent));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        for (final l in lines)
          () {
            final used = l.used;
            final color = l.over
                ? tints.expense
                : used == null
                    ? c.primary.withValues(alpha: 0.55)
                    : used >= 0.85
                        ? Palette.amber[500]!
                        : tints.income;
            final fraction = used != null ? math.min(1.0, used) : (top == 0 ? 0.0 : l.spent / top);
            return Column(
              key: ValueKey(l.category),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                Row(
                  spacing: Spacing.sm,
                  children: [
                    Icon(financeCategoryIcon(l.category), size: 14, color: c.mutedForeground),
                    Expanded(child: AppText(financeCategoryLabel(l.category), variant: TextVariant.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Flexible(
                      child: AppText(
                        l.budget == null ? formatRupees(l.spent) : '${formatRupees(l.spent)} / ${formatRupees(l.budget)}',
                        variant: TextVariant.caption,
                        fontWeight: FontWeight.w600,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                Container(
                  height: 6,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(3)),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(widthFactor: fraction, child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)))),
                ),
                if (l.over) AppText('Over budget by ${formatRupees(l.spent - l.budget!)}', variant: TextVariant.caption, color: tints.expense),
              ],
            );
          }(),
      ],
    );
  }
}

// ---------------------------------------------------------------- rows

/// One cashbook line: fee, other income or expense.
class FinanceTxnRow extends ConsumerWidget {
  final FinanceTxn txn;
  final VoidCallback? onTap;
  /// Card chrome for standalone list rows; plain inside an existing card.
  final bool framed;
  /// Tutor id → name, for salary rows.
  final Map<String, String> tutorNames;
  const FinanceTxnRow({super.key, required this.txn, this.onTap, this.framed = false, this.tutorNames = const {}});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tints = financeTints(ref.watch(isDarkProvider));
    final t = txn;
    final tint = t.isIn ? tints.income : tints.expense;
    final e = t.entry;
    final who = e?.tutorId != null ? tutorNames[e!.tutorId] : null;
    final meta = [
      financeCategoryLabel(t.category),
      if (who != null) who else if (e?.paidTo != null) e!.paidTo!,
      financeMethodLabel(t.method),
      formatDisplayDate(t.date, 'd MMM'),
    ].join(' · ');

    final row = Row(
      spacing: Spacing.md,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: Icon(financeCategoryIcon(t.category), size: 17, color: tint),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              AppText(t.title.isEmpty ? financeCategoryLabel(t.category) : t.title, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              AppText(meta, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 2,
          children: [
            AppText('${t.isIn ? '+' : '−'}${formatRupees(t.amount, decimals: t.amount % 100 != 0)}', variant: TextVariant.label, fontWeight: FontWeight.w700, color: tint),
            if (e != null && (e.isRecurring || e.receiptUrl != null))
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (e.isRecurring) Icon(LucideIcons.repeat, size: 12, color: c.mutedForeground, semanticLabel: 'Recurring'),
                  if (e.receiptUrl != null) Icon(LucideIcons.paperclip, size: 12, color: c.mutedForeground, semanticLabel: 'Receipt attached'),
                ],
              ),
          ],
        ),
      ],
    );

    final body = Padding(padding: EdgeInsets.symmetric(horizontal: framed ? Spacing.md : 0, vertical: framed ? Spacing.md : Spacing.sm), child: row);
    final boxed = framed
        ? Container(
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: c.cardBorder, width: 1 / MediaQuery.devicePixelRatioOf(context))),
            child: body,
          )
        : body;
    return onTap == null ? boxed : Tap(onTap: onTap, scale: 0.98, semanticsLabel: '${t.title}, ${formatRupees(t.amount)}', child: boxed);
  }
}

// ---------------------------------------------------------------- add / edit sheet

typedef SaveEntryFn = Future<bool> Function(FinanceEntry entry, PickedFile? receipt);

/// Add / edit an expense or other-income row. [onSave] uploads [receipt] (if any) and writes the row.
class FinanceEntrySheet extends HookConsumerWidget {
  final EntryKind kind;
  final FinanceEntry? entry;
  final String today;
  final List<TutorOption> tutors;
  final SaveEntryFn onSave;
  final Future<bool> Function()? onDelete;
  const FinanceEntrySheet({super.key, required this.kind, this.entry, required this.today, this.tutors = const [], required this.onSave, this.onDelete});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final e = entry;
    final isExpense = kind == EntryKind.expense;
    final category = useState<String?>(e?.category);
    final title = useTextEditingController(text: e?.title ?? '');
    final amount = useTextEditingController(text: e == null ? '' : paiseToInput(e.amount));
    final date = useState(e?.date ?? today);
    final method = useState(e?.method ?? 'cash');
    final paidTo = useTextEditingController(text: e?.paidTo ?? '');
    final reference = useTextEditingController(text: e?.referenceNo ?? '');
    final notes = useTextEditingController(text: e?.notes ?? '');
    final recurring = useState(e?.isRecurring ?? false);
    final tutorId = useState<String?>(e?.tutorId);
    final receiptUrl = useState<String?>(e?.receiptUrl);
    final receipt = useState<PickedFile?>(null);
    final errors = useState<Map<String, String>>(const {});
    final busy = useState(false);
    final noun = isExpense ? 'expense' : 'income';

    void clearError(String field) {
      if (errors.value.containsKey(field)) errors.value = {...errors.value}..remove(field);
    }

    Future<void> save() async {
      final errs = validateFinanceEntry(kind: kind, category: category.value ?? '', title: title.text, amount: amount.text, date: date.value, today: today);
      if (errs.isNotEmpty) {
        errors.value = errs;
        haptics.errorPattern();
        return;
      }
      final salary = category.value == 'salary';
      busy.value = true;
      final ok = await onSave(
        FinanceEntry(
          kind: kind,
          id: e?.id ?? '',
          category: category.value!,
          title: title.text,
          amount: parseRupeesToPaise(amount.text)!,
          date: date.value,
          method: method.value,
          paidTo: paidTo.text,
          tutorId: salary ? tutorId.value : null,
          batchId: e?.batchId,
          referenceNo: reference.text,
          notes: notes.text,
          receiptUrl: receiptUrl.value,
          isRecurring: isExpense && recurring.value,
          createdAt: e?.createdAt,
        ),
        receipt.value,
      );
      if (!context.mounted) return;
      busy.value = false;
      if (ok) Navigator.of(context).pop();
    }

    Future<void> remove() async {
      if (!await confirm(context, 'Delete "${e!.title}" (${formatRupees(e.amount)})? This cannot be undone.', title: 'Delete $noun?', confirmLabel: 'Delete', destructive: true)) return;
      busy.value = true;
      final ok = await onDelete!();
      if (!context.mounted) return;
      busy.value = false;
      if (ok) Navigator.of(context).pop();
    }

    Future<void> viewReceipt() async {
      try {
        await openFile(await resolveStoredFileUrl(receiptUrl.value!));
      } catch (err) {
        toast.error('Could not open receipt', errorMessage(err));
      }
    }

    return SheetForm(
      busy: busy.value,
      footer: Row(
        spacing: Spacing.sm,
        children: [
          if (onDelete != null)
            AppIconButton(
              icon: Icon(LucideIcons.trash2, size: 18, color: c.destructive),
              accessibilityLabel: 'Delete $noun',
              onPressed: busy.value ? null : remove,
            ),
          Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: busy.value ? null : () => Navigator.of(context).pop())),
          Expanded(flex: 2, child: AppButton(title: e == null ? 'Save' : 'Update', onPressed: save, loading: busy.value)),
        ],
      ),
      children: [
        AppSelect<String>(
          label: 'Category',
          required: true,
          value: category.value,
          error: errors.value['category'],
          options: [for (final k in kind.categories) SelectOption(value: k, label: financeCategoryLabel(k))],
          onChanged: (v) {
            category.value = v;
            clearError('category');
          },
        ),
        if (isExpense && category.value == 'salary' && tutors.isNotEmpty)
          AppSelect<String>(
            label: 'Tutor',
            placeholder: 'Pick the tutor paid (optional)',
            searchable: tutors.length > 8,
            value: tutorId.value,
            options: [for (final t in tutors) SelectOption(value: t.id, label: t.name)],
            onChanged: (id) {
              tutorId.value = id;
              final name = tutors.firstWhere((t) => t.id == id).name;
              if (title.text.trim().isEmpty) title.text = 'Salary – $name';
              if (paidTo.text.trim().isEmpty) paidTo.text = name;
              clearError('title');
            },
          ),
        AppInput(label: 'Title', required: true, controller: title, error: errors.value['title'], maxLength: 120, textCapitalization: TextCapitalization.sentences, onChanged: (_) => clearError('title')),
        AppInput(
          label: 'Amount',
          required: true,
          controller: amount,
          error: errors.value['amount'],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          left: const AppText('₹', tone: TextTone.muted),
          placeholder: '0',
          onChanged: (_) => clearError('amount'),
        ),
        DateField(
          label: 'Date',
          required: true,
          value: date.value,
          maximumDate: DateTime.parse(today),
          error: errors.value['date'],
          onChanged: (v) {
            date.value = v;
            clearError('date');
          },
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            const FieldLabel('Paid via'),
            Segmented<String>(
              scrollable: true,
              value: method.value,
              onChanged: (m) => method.value = m,
              options: [for (final m in financeMethods) SegmentOption(value: m, label: financeMethodLabel(m))],
            ),
          ],
        ),
        if (isExpense) ...[
          AppInput(label: 'Paid to', controller: paidTo, placeholder: 'Shop, landlord, person…', maxLength: 120),
          AppInput(label: 'Reference no.', controller: reference, placeholder: 'UTR / bill / cheque no.', maxLength: 80),
        ],
        AppInput(label: 'Notes', controller: notes, multiline: true, maxLength: 1000),
        if (isExpense) ...[
          Row(
            spacing: Spacing.sm,
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('Repeats every month', variant: TextVariant.label),
                    AppText("Included when you repeat last month's recurring expenses", variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
              Switch.adaptive(value: recurring.value, onChanged: (v) => recurring.value = v),
            ],
          ),
          if (receipt.value != null || receiptUrl.value != null)
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.paperclip, size: 16, color: c.mutedForeground),
                Expanded(child: AppText(receipt.value?.name ?? 'Receipt attached', variant: TextVariant.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (receipt.value == null) AppButton(title: 'View', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: viewReceipt),
                AppIconButton(
                  icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
                  accessibilityLabel: 'Remove receipt',
                  onPressed: () {
                    receipt.value = null;
                    receiptUrl.value = null;
                  },
                ),
              ],
            )
          else
            AppButton(
              title: 'Attach receipt photo',
              variant: ButtonVariant.outline,
              icon: Icon(LucideIcons.camera, size: 16, color: c.foreground),
              onPressed: () async {
                final f = await pickAttachment(context, allowDocuments: false);
                if (f != null) receipt.value = f;
              },
            ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- budgets sheet

/// Monthly limit per expense category. Blank = no budget.
class BudgetsSheet extends HookConsumerWidget {
  final Map<String, int> limits;
  /// Spend per category in [periodLabel], for context.
  final Map<String, int> spent;
  final String periodLabel;
  final Future<bool> Function(Map<String, int?> changes) onSave;
  const BudgetsSheet({super.key, required this.limits, required this.spent, required this.periodLabel, required this.onSave});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctls = useMemoized(() => {for (final k in expenseCategories) k: TextEditingController(text: limits[k] == null ? '' : paiseToInput(limits[k]!))});
    useEffect(
      () => () {
        for (final t in ctls.values) {
          t.dispose();
        }
      },
      [ctls],
    );
    final errors = useState<Map<String, String>>(const {});
    final busy = useState(false);

    Future<void> save() async {
      final errs = <String, String>{};
      final changes = <String, int?>{};
      for (final k in expenseCategories) {
        final text = ctls[k]!.text.trim();
        final v = text.isEmpty ? null : parseRupeesToPaise(text);
        if (text.isNotEmpty && (v == null || v <= 0 || v > maxEntryPaise)) {
          errs[k] = 'Enter a valid amount';
        } else if (v != limits[k]) {
          changes[k] = v;
        }
      }
      if (errs.isNotEmpty) {
        errors.value = errs;
        haptics.errorPattern();
        return;
      }
      if (changes.isEmpty) {
        Navigator.of(context).pop();
        return;
      }
      busy.value = true;
      final ok = await onSave(changes);
      if (!context.mounted) return;
      busy.value = false;
      if (ok) Navigator.of(context).pop();
    }

    return SheetForm(
      busy: busy.value,
      footer: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: busy.value ? null : () => Navigator.of(context).pop())),
          Expanded(flex: 2, child: AppButton(title: 'Save budgets', onPressed: save, loading: busy.value)),
        ],
      ),
      children: [
        for (final k in expenseCategories)
          Row(
            key: ValueKey(k),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(financeCategoryLabel(k), variant: TextVariant.label, maxLines: 2),
                      if ((spent[k] ?? 0) > 0) AppText('${formatRupees(spent[k])} in $periodLabel', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 132,
                child: AppInput(
                  controller: ctls[k],
                  placeholder: 'No limit',
                  error: errors.value[k],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  left: const AppText('₹', tone: TextTone.muted),
                  minHeight: 44,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
