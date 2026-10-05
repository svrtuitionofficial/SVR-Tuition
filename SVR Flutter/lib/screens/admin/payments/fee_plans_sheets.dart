/// Sheets of the Fee Plans screen: set a batch's monthly fee from a month, and add / edit a student's custom fee or
/// concession (sibling, scholarship, ...) with a live "₹1,500 − 10% Sibling = ₹1,350/month" preview.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatRupees;
import '../../../lib/fee_engine.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'finance_math.dart' show maxEntryPaise, paiseToInput, parseRupeesToPaise;
import 'payments_common.dart' show SheetForm;

/// Month choices for pickers: two years back to one year ahead, newest first.
List<SelectOption<int>> monthOptions({int back = 24, int ahead = 12, DateTime? now}) {
  final n = now ?? DateTime.now();
  final cur = ymOf(n.year, n.month);
  return [for (var ym = cur + ahead; ym >= cur - back; ym--) SelectOption(value: ym, label: ymLabel(ym))];
}

int currentYm([DateTime? now]) {
  final n = now ?? DateTime.now();
  return ymOf(n.year, n.month);
}

class FeeBatch {
  final String id;
  final String name;
  final String? subject;
  const FeeBatch({required this.id, required this.name, this.subject});
}

/// "Set monthly fee" for one batch. Resolves true when something was saved or deleted.
Future<bool?> showBatchPlanSheet(BuildContext context, {required FeeBatch batch, required List<FeePlan> plans}) => showAppSheet<bool>(
      context,
      title: 'Monthly fee · ${batch.name}',
      subtitle: 'Students in this batch pay this from the chosen month',
      scroll: false,
      builder: (_) => _BatchPlanSheet(batch: batch, plans: plans),
    );

class _BatchPlanSheet extends HookConsumerWidget {
  final FeeBatch batch;
  final List<FeePlan> plans;
  const _BatchPlanSheet({required this.batch, required this.plans});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final now = currentYm();
    final current = plans.where((p) => p.fromYm <= now).fold<FeePlan?>(null, (b, p) => b == null || p.fromYm > b.fromYm ? p : b);
    final amount = useState(current == null ? '' : paiseToInput(current.monthlyFeePaise));
    final from = useState(now);
    final notes = useState('');
    final error = useState<String?>(null);
    final saving = useState(false);
    final sorted = [...plans]..sort((a, b) => b.fromYm - a.fromYm);

    Future<void> save() async {
      final paise = parseRupeesToPaise(amount.value);
      if (paise == null || paise <= 0 || paise > 10000000) {
        error.value = 'Enter the monthly fee, e.g. 1500';
        return;
      }
      saving.value = true;
      try {
        await supabase.from('fee_plans').upsert({
          'batch_id': batch.id,
          'monthly_fee': paise,
          'effective_from': ymToDate(from.value),
          'notes': notes.value.trim().isEmpty ? null : notes.value.trim(),
        }, onConflict: 'batch_id,effective_from');
        toast.success('Fee set: ${formatRupees(paise)}/month', '${batch.name}, from ${ymLabel(from.value)}');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error(errorMessage(e, 'Could not save the fee'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Future<void> remove(FeePlan p) async {
      if (p.id == null) return;
      final ok = await confirm(context, 'Remove the ${formatRupees(p.monthlyFeePaise)} fee from ${ymLabel(p.fromYm)}? Months from then use the previous fee.', title: 'Remove fee', destructive: true);
      if (!ok || !context.mounted) return;
      saving.value = true;
      try {
        await supabase.from('fee_plans').delete().eq('id', p.id!);
        toast.success('Fee from ${ymLabel(p.fromYm)} removed');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error(errorMessage(e, 'Could not remove the fee'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return SheetForm(
      busy: saving.value,
      footer: AppButton(title: 'Save fee', onPressed: save, loading: saving.value, disabled: saving.value, fullWidth: true),
      children: [
        AppInput(
          label: 'Monthly fee (₹)',
          value: amount.value,
          onChanged: (v) {
            amount.value = v;
            error.value = null;
          },
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
          error: error.value,
          required: true,
          enabled: !saving.value,
        ),
        AppSelect<int>(label: 'From month', value: from.value, options: monthOptions(), onChanged: (v) => from.value = v, disabled: saving.value, hint: 'Earlier months keep their old fee.'),
        AppInput(label: 'Note (optional)', value: notes.value, onChanged: (v) => notes.value = v, maxLength: 300, enabled: !saving.value, placeholder: 'e.g. 2026-27 fee revision'),
        if (sorted.isNotEmpty) ...[
          const SectionHeader(title: 'Fee history'),
          for (final p in sorted)
            ListRow(
              key: ValueKey(p.id ?? '${p.fromYm}'),
              title: '${formatRupees(p.monthlyFeePaise)}/month',
              subtitle: 'From ${ymLabel(p.fromYm)}${p.fromYm > now ? ' · upcoming' : (identical(p, current) ? ' · current' : '')}${p.notes == null ? '' : ' · ${p.notes}'}',
              right: AppIconButton(label: 'Remove', size: 36, onPressed: saving.value ? null : () => remove(p), icon: Icon(LucideIcons.trash2, size: 16, color: c.destructive)),
            ),
        ],
      ],
    );
  }
}

class FeeStudent {
  final String id;
  final String name;
  const FeeStudent(this.id, this.name);
}

/// Plan total for a student in [ym] from their enrollments (for the override preview).
typedef PlanBaseOf = int? Function(String studentId, int ym);

const _labels = ['Sibling', 'Scholarship', 'Staff child', 'Early bird', 'Other'];

/// Add / edit a student's custom fee or concession. Resolves true when saved or deleted.
Future<bool?> showOverrideSheet(
  BuildContext context, {
  required List<FeeStudent> students,
  required PlanBaseOf planBaseOf,
  FeeOverride? editing,
  String? studentName,
}) =>
    showAppSheet<bool>(
      context,
      title: editing == null ? 'Add concession / custom fee' : 'Edit ${studentName ?? 'concession'}',
      subtitle: 'Overrides the batch fee for this student',
      scroll: false,
      builder: (_) => _OverrideSheet(students: students, planBaseOf: planBaseOf, editing: editing),
    );

class _OverrideSheet extends HookConsumerWidget {
  final List<FeeStudent> students;
  final PlanBaseOf planBaseOf;
  final FeeOverride? editing;
  const _OverrideSheet({required this.students, required this.planBaseOf, this.editing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final e = editing;
    final studentId = useState<String?>(e?.studentId);
    final useCustom = useState(e?.customFeePaise != null);
    final custom = useState(e?.customFeePaise == null ? '' : paiseToInput(e!.customFeePaise!));
    final dType = useState(e?.discountType ?? DiscountType.percent);
    final dValue = useState(e == null ? '10' : (e.discountType == DiscountType.flat ? paiseToInput(e.discountValue) : '${e.discountValue}'));
    final label = useState(e?.label ?? 'Sibling');
    final reason = useState(e?.reason ?? '');
    final from = useState(e?.fromYm ?? currentYm());
    final to = useState<int>(e?.toYm ?? -1);
    final errors = useState<Map<String, String>>(const {});
    final saving = useState(false);

    final customPaise = useCustom.value ? parseRupeesToPaise(custom.value) : null;
    final discountValue = switch (dType.value) {
      DiscountType.none => 0,
      DiscountType.percent => int.tryParse(dValue.value.trim()) ?? -1,
      DiscountType.flat => parseRupeesToPaise(dValue.value) ?? -1,
    };
    final draft = FeeOverride(
      studentId: studentId.value ?? '',
      customFeePaise: customPaise,
      discountType: dType.value,
      discountValue: discountValue < 0 ? 0 : discountValue,
      label: dType.value == DiscountType.none ? null : label.value,
      fromYm: from.value,
      toYm: to.value < 0 ? null : to.value,
    );
    final name = students.where((s) => s.id == studentId.value).firstOrNull?.name ?? 'Student';
    final preview = studentId.value == null ? null : overridePreview(name, draft, planBaseOf(studentId.value!, from.value));

    Future<void> save() async {
      final errs = <String, String>{};
      if (studentId.value == null) errs['student'] = 'Choose a student';
      if (useCustom.value && (customPaise == null || customPaise > maxEntryPaise)) errs['custom'] = 'Enter the fee, e.g. 1200 (0 = free)';
      if (dType.value == DiscountType.percent && (discountValue < 1 || discountValue > 100)) errs['discount'] = 'Enter 1 to 100';
      if (dType.value == DiscountType.flat && discountValue <= 0) errs['discount'] = 'Enter the amount off, e.g. 200';
      if (!useCustom.value && dType.value == DiscountType.none) errs['discount'] = 'Set a custom fee or a discount';
      if (to.value >= 0 && to.value < from.value) errs['to'] = 'Must be on or after the start month';
      errors.value = errs;
      if (errs.isNotEmpty) return;
      saving.value = true;
      final row = {
        'student_id': studentId.value,
        'custom_fee': customPaise,
        'discount_type': dType.value.name,
        'discount_value': dType.value == DiscountType.none ? 0 : discountValue,
        'label': dType.value == DiscountType.none ? null : label.value,
        'reason': reason.value.trim().isEmpty ? null : reason.value.trim(),
        'valid_from': ymToDate(from.value),
        'valid_to': to.value < 0 ? null : ymToDate(to.value),
      };
      try {
        if (e?.id != null) {
          await supabase.from('student_fee_overrides').update(row).eq('id', e!.id!);
        } else {
          await supabase.from('student_fee_overrides').insert(row);
        }
        toast.success('Saved', preview);
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error(errorMessage(err, 'Could not save'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Future<void> remove() async {
      final ok = await confirm(context, '$name goes back to the batch fee from ${ymLabel(e!.fromYm)}.', title: 'Remove concession', destructive: true);
      if (!ok || !context.mounted) return;
      saving.value = true;
      try {
        await supabase.from('student_fee_overrides').delete().eq('id', e.id!);
        toast.success('Concession removed for $name');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error(errorMessage(err, 'Could not remove'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final toOptions = [const SelectOption(value: -1, label: 'Ongoing'), ...monthOptions(back: 12, ahead: 24)];

    return SheetForm(
      busy: saving.value,
      footer: Row(
        spacing: Spacing.sm,
        children: [
          if (e?.id != null) Expanded(child: AppButton(title: 'Remove', variant: ButtonVariant.outline, onPressed: saving.value ? null : remove, icon: Icon(LucideIcons.trash2, size: 15, color: c.destructive))),
          Expanded(flex: 2, child: AppButton(title: 'Save', onPressed: save, loading: saving.value, disabled: saving.value)),
        ],
      ),
      children: [
        AppSelect<String>(
          label: 'Student',
          value: studentId.value,
          options: [for (final s in students) SelectOption(value: s.id, label: s.name)],
          onChanged: (v) => studentId.value = v,
          searchable: true,
          required: true,
          disabled: e != null || saving.value,
          error: errors.value['student'],
        ),
        Row(
          children: [
            const Expanded(child: AppText('Custom monthly fee', variant: TextVariant.label, fontWeight: FontWeight.w700)),
            Switch.adaptive(value: useCustom.value, onChanged: saving.value ? null : (v) => useCustom.value = v),
          ],
        ),
        if (useCustom.value)
          AppInput(
            label: 'Fee per month (₹)',
            value: custom.value,
            onChanged: (v) => custom.value = v,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            hint: 'Replaces the batch fee. 0 = free.',
            error: errors.value['custom'],
            enabled: !saving.value,
          ),
        const AppText('Discount', variant: TextVariant.label, fontWeight: FontWeight.w700),
        Segmented<DiscountType>(
          value: dType.value,
          options: const [SegmentOption(value: DiscountType.none, label: 'None'), SegmentOption(value: DiscountType.percent, label: '% off'), SegmentOption(value: DiscountType.flat, label: '₹ off')],
          onChanged: (v) => dType.value = v,
        ),
        if (dType.value != DiscountType.none) ...[
          AppInput(
            label: dType.value == DiscountType.percent ? 'Percent off' : 'Amount off per month (₹)',
            value: dValue.value,
            onChanged: (v) => dValue.value = v,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            error: errors.value['discount'],
            enabled: !saving.value,
          ),
          Wrap(
            spacing: Spacing.xs,
            runSpacing: Spacing.xs,
            children: [for (final l in _labels) AppChip(label: l, selected: label.value == l, onTap: () => label.value = l)],
          ),
        ] else if (errors.value['discount'] != null)
          AppText(errors.value['discount']!, variant: TextVariant.caption, color: c.destructive),
        AppSelect<int>(label: 'From month', value: from.value, options: monthOptions(), onChanged: (v) => from.value = v, disabled: saving.value),
        AppSelect<int>(label: 'Until', value: to.value, options: toOptions, onChanged: (v) => to.value = v, disabled: saving.value, error: errors.value['to']),
        AppInput(label: 'Reason (optional)', value: reason.value, onChanged: (v) => reason.value = v, maxLength: 300, enabled: !saving.value, placeholder: 'e.g. Brother Arjun also studies here'),
        if (preview != null)
          Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: c.border)),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.calculator, size: 16, color: c.mutedForeground),
                Expanded(child: AppText(preview, variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 3)),
              ],
            ),
          ),
      ],
    );
  }
}
