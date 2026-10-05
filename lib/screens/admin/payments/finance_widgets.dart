import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/date_utils.dart' show formatDisplayDateIST, monthNames;
import '../../../lib/haptics.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'finance_math.dart';

const _tabular = [FontFeature.tabularFigures()];
const tabularStyle = TextStyle(fontFeatures: _tabular);

/// Period chips + custom range inputs + the resolved range label (web `FinancePeriodBar`).
class FinancePeriodBar extends StatelessWidget {
  final PeriodKind kind;
  final DateRange range;
  final String today;
  final void Function(PeriodKind kind, DateRange? custom) onChange;
  const FinancePeriodBar({super.key, required this.kind, required this.range, required this.today, required this.onChange});

  @override
  Widget build(BuildContext context) {
    final max = DateTime.parse(today);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: Spacing.sm,
            children: [
              for (final k in PeriodKind.values)
                AppChip(
                  label: periodLabels[k]!,
                  selected: kind == k,
                  onTap: () {
                    haptics.selection();
                    onChange(k, k == PeriodKind.custom ? range : null);
                  },
                ),
            ],
          ),
        ),
        if (kind == PeriodKind.custom)
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: DateField(label: 'From', value: range.start, maximumDate: max, onChanged: (v) => onChange(PeriodKind.custom, DateRange(v, range.end))),
              ),
              Expanded(
                child: DateField(label: 'To', value: range.end, maximumDate: max, onChanged: (v) => onChange(PeriodKind.custom, DateRange(range.start, v))),
              ),
            ],
          ),
        AppText(rangeLabel(range), variant: TextVariant.small, tone: TextTone.muted),
      ],
    );
  }
}

/// One cashbook line (web `FinanceTxnRow`).
class FinanceTxnRow extends ConsumerWidget {
  final FinanceTxn txn;

  /// Opens the entry for editing (expenses / other income); null for fee rows.
  final VoidCallback? onTap;
  const FinanceTxnRow({super.key, required this.txn, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tint = txn.isIn ? Palette.emerald[600]! : Palette.rose[600]!;
    final meta = [categoryLabel(txn.category), methodLabel(txn.method), formatDisplayDateIST(txn.date), ?txn.entry?.paidTo].join(' · ');
    final row = _row(tint, meta);
    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: 'Edit ${txn.title}',
      child: Tap(onTap: onTap, child: row),
    );
  }

  Widget _row(Color tint, String meta) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kTouchTarget),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
        child: Row(
          spacing: Spacing.sm,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.1), shape: BoxShape.circle),
              child: Icon(txn.isIn ? LucideIcons.arrowDownLeft : LucideIcons.arrowUpRight, size: 16, color: tint),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(txn.title.isNotEmpty ? txn.title : categoryLabel(txn.category), variant: TextVariant.label, fontWeight: FontWeight.w600, maxLines: 1),
                  AppText(meta, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                ],
              ),
            ),
            AppText('${txn.isIn ? '+' : '−'}${rupees(txn.amount)}', variant: TextVariant.label, fontWeight: FontWeight.w700, color: tint, style: tabularStyle),
          ],
        ),
      ),
    );
  }
}

/// Overdue ageing: one tappable tile per bucket (count + amount).
class AgeingBuckets extends ConsumerWidget {
  final List<AgeBucket> buckets;

  /// Bucket index; null hides the tap affordance.
  final void Function(int index)? onTap;
  final int? selected;
  const AgeingBuckets({super.key, required this.buckets, this.onTap, this.selected});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tints = [Palette.amber[600]!, Palette.orange[600]!, Palette.rose[600]!];
    Widget tile(int i) {
      final b = buckets[i];
      final tint = tints[i];
      final body = Container(
        constraints: const BoxConstraints(minHeight: kTouchTarget),
        padding: const EdgeInsets.all(Spacing.sm),
        decoration: BoxDecoration(
          color: selected == i ? tint.withValues(alpha: 0.12) : c.muted,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: selected == i ? tint : Colors.transparent),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppText(b.label, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: AppText(rupees(b.amount), variant: TextVariant.label, fontWeight: FontWeight.w800, color: tint, style: tabularStyle, maxLines: 1),
            ),
            AppText(
              '${b.count} payment${b.count == 1 ? '' : 's'} · ${b.students.length} student${b.students.length == 1 ? '' : 's'}',
              variant: TextVariant.caption,
              tone: TextTone.muted,
              maxLines: 2,
              style: tabularStyle,
            ),
          ],
        ),
      );
      if (onTap == null) return body;
      return Semantics(
        button: true,
        label: 'Overdue ${b.label}: ${b.count} payments',
        child: Tap(onTap: () => onTap!(i), child: body),
      );
    }

    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 300
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [for (var i = 0; i < buckets.length; i++) tile(i)])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [for (var i = 0; i < buckets.length; i++) Expanded(child: tile(i))],
            ),
    );
  }
}

/// Collected vs expected per fee month: paired bars on one canvas, month labels and a legend below.
class CollectionChart extends ConsumerWidget {
  final List<FeeMonth> months;
  const CollectionChart({super.key, required this.months});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final collectedColor = Palette.emerald[500]!;
    final expectedColor = c.mutedForeground.withValues(alpha: 0.35);
    final summary = months.map((m) => '${monthNames[m.month - 1]}: ${rupees(m.collected)} of ${rupees(m.expected)}').join('; ');
    Widget legend(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
        ),
        AppText(label, variant: TextVariant.caption, tone: TextTone.muted),
      ],
    );
    return Semantics(
      label: 'Collected versus expected fees. $summary',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.xs,
        children: [
          SizedBox(
            height: 120,
            child: RepaintBoundary(child: CustomPaint(painter: _BarsPainter(months, collectedColor, expectedColor, c.border))),
          ),
          Row(
            children: [
              for (final m in months)
                Expanded(
                  child: AppText(
                    monthNames[m.month - 1].substring(0, 3),
                    variant: TextVariant.caption,
                    tone: TextTone.muted,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                  ),
                ),
            ],
          ),
          Wrap(spacing: Spacing.md, runSpacing: 4, children: [legend(collectedColor, 'Collected'), legend(expectedColor, 'Expected')]),
        ],
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  final List<FeeMonth> months;
  final Color collected, expected, axis;
  _BarsPainter(this.months, this.collected, this.expected, this.axis);

  @override
  void paint(Canvas canvas, Size size) {
    if (months.isEmpty) return;
    final top = months.fold<int>(1, (m, x) => math.max(m, math.max(x.expected, x.collected)));
    final slot = size.width / months.length;
    final bar = math.min(16.0, slot * 0.3);
    final pE = Paint()..color = expected;
    final pC = Paint()..color = collected;
    for (var i = 0; i < months.length; i++) {
      final cx = slot * i + slot / 2;
      void draw(int v, double left, Paint p) {
        final h = size.height * v / top;
        if (h <= 0) return;
        canvas.drawRRect(
          RRect.fromRectAndCorners(Rect.fromLTWH(left, size.height - h, bar, h), topLeft: const Radius.circular(3), topRight: const Radius.circular(3)),
          p,
        );
      }

      draw(months[i].expected, cx - bar - 1, pE);
      draw(months[i].collected, cx + 1, pC);
    }
    canvas.drawLine(Offset(0, size.height - 0.5), Offset(size.width, size.height - 0.5), Paint()..color = axis);
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.months != months || old.collected != collected || old.expected != expected || old.axis != axis;
}

/// Monthly limit per expense category (web `BudgetsDialog`); blank = no budget. Returns only the changed categories
/// (null = cleared) after [onSave] succeeds, or null when cancelled.
Future<void> showBudgetsSheet(
  BuildContext context, {
  required Map<String, int> limits,
  required Map<String, int> spent,
  required String periodLabel,
  required Future<bool> Function(Map<String, int?> changes) onSave,
}) => showAppSheet<void>(
  context,
  title: 'Monthly budgets',
  subtitle: 'Leave blank for no limit',
  scroll: false,
  builder: (_) => _BudgetsForm(limits: limits, spent: spent, periodLabel: periodLabel, onSave: onSave),
);

class _BudgetsForm extends HookWidget {
  final Map<String, int> limits, spent;
  final String periodLabel;
  final Future<bool> Function(Map<String, int?> changes) onSave;
  const _BudgetsForm({required this.limits, required this.spent, required this.periodLabel, required this.onSave});

  @override
  Widget build(BuildContext context) {
    final ctls = useMemoized(() => {for (final k in expenseCategories) k: TextEditingController(text: limits[k] == null ? '' : paiseToInput(limits[k]!))});
    useEffect(
      () => () {
        for (final c in ctls.values) {
          c.dispose();
        }
      },
      const [],
    );
    final errors = useState(<String, String>{});
    final busy = useState(false);

    Future<void> save() async {
      final errs = <String, String>{};
      final changes = <String, int?>{};
      for (final k in expenseCategories) {
        final t = ctls[k]!.text.trim();
        final v = t.isEmpty ? null : parseRupeesToPaise(t);
        if (t.isNotEmpty && (v == null || v <= 0 || v > maxEntryPaise)) {
          errs[k] = 'Enter a valid amount';
        } else if (v != limits[k]) {
          changes[k] = v;
        }
      }
      errors.value = errs;
      if (errs.isNotEmpty) return;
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

    return PopScope(
      canPop: !busy.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              addAutomaticKeepAlives: false,
              itemCount: expenseCategories.length,
              itemBuilder: (_, i) {
                final k = expenseCategories[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: Spacing.sm),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppText(categoryLabel(k), variant: TextVariant.label, maxLines: 2),
                              if ((spent[k] ?? 0) > 0)
                                AppText('${rupees(spent[k]!)} in $periodLabel', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 130,
                        child: AppInput(
                          placeholder: 'No limit',
                          controller: ctls[k],
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          error: errors.value[k],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Expanded(
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: busy.value ? null : () => Navigator.of(context).pop()),
                ),
                Expanded(
                  child: AppButton(title: busy.value ? 'Saving…' : 'Save budgets', loading: busy.value, onPressed: busy.value ? null : save),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
