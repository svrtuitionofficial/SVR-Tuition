/// Fee Plans screen content (data, tabs, rules form) without the route scaffold, so it can be layout-tested alone.
library;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/supabase.dart';
import '../../../hooks/use_windowed.dart';
import '../../../lib/date_utils.dart' show formatRupees;
import '../../../lib/fee_engine.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/paged_select.dart' show idChunks;
import 'fee_plans_sheets.dart';
import 'finance_math.dart' show paiseToInput, parseRupeesToPaise;

class FeeAdminData {
  final List<FeeBatch> batches;
  final List<FeePlan> plans;
  final List<FeeOverride> overrides;

  /// Student id → name, for the override list.
  final Map<String, String> names;

  /// Student id → active enrollments, for the override previews.
  final Map<String, List<FeeEnrollment>> enrollments;
  final FeeRules rules;
  const FeeAdminData({required this.batches, required this.plans, required this.overrides, required this.names, required this.enrollments, required this.rules});

  /// Batch plan total for a student in [ym] (null = none of their batches has a plan).
  int? planBaseOf(String studentId, int ym) => FeeSchedule(plans: plans, enrollments: enrollments[studentId] ?? const []).planTotal(ym);
}

Future<Map<String, List<FeeEnrollment>>> _enrollmentsOf(List<String> studentIds, FeeRules rules) async {
  final out = <String, List<FeeEnrollment>>{};
  for (final chunk in idChunks(studentIds)) {
    final rows = await supabase.from('enrollments').select('student_id, batch_id, enrolled_at').eq('is_active', true).inFilter('student_id', chunk).limit(5000);
    for (final r in rows) {
      (out['${r['student_id']}'] ??= []).add(FeeEnrollment.fromJson(r, rules));
    }
  }
  return out;
}

Future<FeeAdminData> loadFeeAdmin() async {
  final res = await Future.wait<Object?>([
    supabase.from('batches').select('id, name, subject').eq('is_active', true).order('name').limit(500),
    supabase.from('fee_plans').select('id, batch_id, monthly_fee, effective_from, notes').order('effective_from', ascending: false).limit(3000),
    supabase.from('student_fee_overrides').select().order('created_at', ascending: false).limit(1000),
    supabase.from('fee_rules').select().limit(1).maybeSingle(),
  ]);
  final rules = res[3] is Map ? FeeRules.fromJson((res[3] as Map).cast<String, dynamic>()) : const FeeRules();
  final overrides = (res[2] as List).map((r) => FeeOverride.fromJson((r as Map).cast<String, dynamic>())).toList();
  final ids = {for (final o in overrides) o.studentId}.toList();
  final names = <String, String>{};
  for (final chunk in idChunks(ids)) {
    for (final r in await supabase.from('profiles').select('id, full_name, email').inFilter('id', chunk)) {
      names['${r['id']}'] = '${r['full_name'] ?? r['email'] ?? 'Student'}';
    }
  }
  return FeeAdminData(
    batches: [for (final b in res[0] as List) FeeBatch(id: '${b['id']}', name: '${b['name'] ?? 'Batch'}', subject: b['subject'] as String?)],
    plans: (res[1] as List).map((r) => FeePlan.fromJson((r as Map).cast<String, dynamic>())).toList(),
    overrides: overrides,
    names: names,
    enrollments: await _enrollmentsOf(ids, rules),
    rules: rules,
  );
}

enum _Tab { batches, students, rules }

/// Everything below the app bar, driven by [data] (separate from the screen for layout tests).
class FeePlansBody extends HookConsumerWidget {
  final FeeAdminData data;
  final void Function(FeeBatch b) onBatch;
  final void Function([FeeOverride? o]) onOverride;
  final Future<bool> Function(FeeRules r) onSaveRules;
  final bool loadingPicker;
  const FeePlansBody({super.key, required this.data, required this.onBatch, required this.onOverride, required this.onSaveRules, this.loadingPicker = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tab = useState(_Tab.batches);
    final now = currentYm();
    final overrides = useMemoized(() => [...data.overrides]..sort((a, b) => (data.names[a.studentId] ?? '').compareTo(data.names[b.studentId] ?? '')), [data]);
    final window = useWindowed(overrides);

    FeePlan? planAt(String batchId, int ym) => FeeSchedule(plans: data.plans).planFor(batchId, ym);
    final withPlan = data.batches.where((b) => planAt(b.id, now) != null).length;

    Widget batchesTab() => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            if (withPlan < data.batches.length)
              _Note(
                icon: LucideIcons.triangleAlert,
                color: Palette.amber[600]!,
                text: '${data.batches.length - withPlan} of ${data.batches.length} batches have no fee yet. Their students keep the old rule (the last amount they paid).',
              ),
            if (data.batches.isEmpty) EmptyState(title: 'No active batches', icon: Icon(LucideIcons.layers, size: 26, color: c.mutedForeground)),
            for (final b in data.batches)
              () {
                final cur = planAt(b.id, now);
                final upcoming = data.plans.where((p) => p.batchId == b.id && p.fromYm > now).fold<FeePlan?>(null, (x, p) => x == null || p.fromYm < x.fromYm ? p : x);
                return AppCard(
                  key: ValueKey(b.id),
                  onTap: () => onBatch(b),
                  child: Row(
                    spacing: Spacing.md,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            AppText(b.name, variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 2),
                            AppText(
                              [
                                if (b.subject != null && b.subject!.isNotEmpty) b.subject!,
                                if (cur != null) 'since ${ymLabel(cur.fromYm)}',
                                if (upcoming != null) '${formatRupees(upcoming.monthlyFeePaise)} from ${ymLabel(upcoming.fromYm)}',
                              ].join(' · '),
                              variant: TextVariant.caption,
                              tone: TextTone.muted,
                              maxLines: 2,
                            ),
                          ],
                        ),
                      ),
                      cur == null
                          ? const AppBadge(label: 'Set fee', tone: BadgeTone.warning)
                          : AppText('${formatRupees(cur.monthlyFeePaise)}/mo', variant: TextVariant.subheading, fontWeight: FontWeight.w800),
                      Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                    ],
                  ),
                );
              }(),
          ],
        );

    Widget studentsTab() => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            AppButton(
              title: loadingPicker ? 'Loading students…' : 'Add concession / custom fee',
              loading: loadingPicker,
              onPressed: loadingPicker ? null : () => onOverride(),
              icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
              fullWidth: true,
            ),
            if (overrides.isEmpty)
              EmptyState(
                title: 'No concessions yet',
                description: 'Add a sibling discount, scholarship or a custom monthly fee for a student.',
                icon: Icon(LucideIcons.percent, size: 26, color: c.mutedForeground),
              ),
            for (final o in window.visible)
              () {
                final name = data.names[o.studentId] ?? 'Student';
                final active = o.coversYm(now);
                final ended = o.toYm != null && o.toYm! < now;
                return AppCard(
                  key: ValueKey(o.id ?? '${o.studentId}${o.fromYm}'),
                  onTap: () => onOverride(o),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 4,
                    children: [
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(child: AppText(overridePreview(name, o, data.planBaseOf(o.studentId, active ? now : o.fromYm)), variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 3)),
                          AppBadge(label: active ? 'Active' : (ended ? 'Ended' : 'Upcoming'), tone: active ? BadgeTone.success : BadgeTone.neutral),
                        ],
                      ),
                      AppText(
                        [
                          '${ymLabel(o.fromYm)} → ${o.toYm == null ? 'ongoing' : ymLabel(o.toYm!)}',
                          if (o.reason != null && o.reason!.isNotEmpty) o.reason!,
                        ].join(' · '),
                        variant: TextVariant.caption,
                        tone: TextTone.muted,
                        maxLines: 2,
                      ),
                    ],
                  ),
                );
              }(),
            ShowMore(remaining: window.remaining, pageSize: window.pageSize, onTap: window.showMore),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        StatGrid(children: [
          StatTile(label: 'Batches with a fee', value: '$withPlan / ${data.batches.length}', icon: Icon(LucideIcons.layers, size: 18, color: Palette.indigo[500]), color: Palette.indigo[500]),
          StatTile(label: 'Concessions', value: '${data.overrides.where((o) => o.coversYm(now)).length}', sub: 'active this month', icon: Icon(LucideIcons.percent, size: 18, color: Palette.emerald[500]), color: Palette.emerald[500]),
        ]),
        Segmented<_Tab>(
          value: tab.value,
          options: const [SegmentOption(value: _Tab.batches, label: 'Batches'), SegmentOption(value: _Tab.students, label: 'Students'), SegmentOption(value: _Tab.rules, label: 'Rules')],
          onChanged: (v) => tab.value = v,
        ),
        switch (tab.value) {
          _Tab.batches => batchesTab(),
          _Tab.students => studentsTab(),
          _Tab.rules => FeeRulesForm(rules: data.rules, onSave: onSaveRules),
        },
      ],
    );
  }
}

class _Note extends ConsumerWidget {
  final IconData icon;
  final Color color;
  final String text;
  const _Note({required this.icon, required this.color, required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: color.withValues(alpha: 0.3))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [Icon(icon, size: 16, color: color), Expanded(child: AppText(text, variant: TextVariant.small))],
        ),
      );
}

/// Due day, grace, late fee, join cutoff and part payments, with a live example of what a family would pay.
class FeeRulesForm extends HookConsumerWidget {
  final FeeRules rules;
  final Future<bool> Function(FeeRules r) onSave;
  const FeeRulesForm({super.key, required this.rules, required this.onSave});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final dueDay = useState(rules.dueDay);
    final grace = useState(rules.graceDays);
    final type = useState(rules.lateFeeType);
    final value = useState(rules.lateFeeType == LateFeeType.flat ? paiseToInput(rules.lateFeeValue) : '${rules.lateFeeValue}');
    final recurring = useState(rules.lateFeeRecurring);
    final cap = useState(rules.lateFeeCapPaise == null || rules.lateFeeCapPaise == 0 ? '' : paiseToInput(rules.lateFeeCapPaise!));
    final cutoff = useState(rules.joinCutoffDay);
    final installments = useState(rules.installmentsAllowed);
    final saving = useState(false);
    final error = useState<String?>(null);

    final lateValue = type.value == LateFeeType.flat ? parseRupeesToPaise(value.value) : int.tryParse(value.value.trim());
    final capPaise = cap.value.trim().isEmpty ? null : parseRupeesToPaise(cap.value);
    final draft = FeeRules(
      dueDay: dueDay.value,
      graceDays: grace.value,
      lateFeeType: type.value,
      lateFeeValue: type.value == LateFeeType.none ? 0 : (lateValue ?? 0),
      lateFeeRecurring: recurring.value,
      lateFeeCapPaise: capPaise,
      joinCutoffDay: cutoff.value,
      installmentsAllowed: installments.value,
    );
    // Example: a ₹1,500 fee unpaid 40 days after its due day.
    final sample = FeeSchedule(rules: draft);
    final n = DateTime.now();
    final exampleLate = sample.lateFeeFor(n.year, n.month, 150000, DateTime(n.year, n.month, draft.dueDay).add(const Duration(days: 40)));

    Future<void> save() async {
      if (type.value != LateFeeType.none && (lateValue == null || lateValue <= 0 || (type.value == LateFeeType.percent && lateValue > 100))) {
        error.value = type.value == LateFeeType.percent ? 'Enter 1 to 100' : 'Enter the late fee, e.g. 50';
        return;
      }
      if (cap.value.trim().isNotEmpty && capPaise == null) {
        error.value = 'Enter the cap in rupees, or leave it empty';
        return;
      }
      error.value = null;
      saving.value = true;
      await onSave(draft);
      if (context.mounted) saving.value = false;
    }

    Widget toggle(String title, String sub, bool v, ValueChanged<bool> on) => Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(title, variant: TextVariant.label, fontWeight: FontWeight.w700),
                  AppText(sub, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
                ],
              ),
            ),
            Switch.adaptive(value: v, onChanged: saving.value ? null : on),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<int>(
          label: 'Fee due on',
          value: dueDay.value,
          options: [for (var i = 1; i <= 28; i++) SelectOption(value: i, label: '${ordinal(i)} of the month')],
          onChanged: (v) => dueDay.value = v,
          hint: 'Families get a reminder with a pay link on this day.',
        ),
        AppSelect<int>(
          label: 'Grace period',
          value: grace.value,
          options: [for (var i = 0; i <= 15; i++) SelectOption(value: i, label: i == 0 ? 'No grace days' : '$i day${i == 1 ? '' : 's'}')],
          onChanged: (v) => grace.value = v,
        ),
        const AppText('Late fee', variant: TextVariant.label, fontWeight: FontWeight.w700),
        Segmented<LateFeeType>(
          value: type.value,
          options: const [SegmentOption(value: LateFeeType.none, label: 'None'), SegmentOption(value: LateFeeType.flat, label: '₹ amount'), SegmentOption(value: LateFeeType.percent, label: '% of fee')],
          onChanged: (v) => type.value = v,
        ),
        if (type.value != LateFeeType.none) ...[
          AppInput(
            label: type.value == LateFeeType.flat ? 'Late fee (₹)' : 'Late fee (% of the month\'s fee)',
            value: value.value,
            onChanged: (v) => value.value = v,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            error: error.value,
          ),
          toggle('Add again every month', 'Charged once more for each further month the fee stays unpaid.', recurring.value, (v) => recurring.value = v),
          AppInput(label: 'Maximum late fee per month\'s fee (₹, optional)', value: cap.value, onChanged: (v) => cap.value = v, keyboardType: const TextInputType.numberWithOptions(decimal: true), placeholder: 'No limit'),
        ],
        AppSelect<int>(
          label: 'Joining mid-month',
          value: cutoff.value,
          options: [for (var i = 1; i <= 31; i++) SelectOption(value: i, label: i == 31 ? 'Always charge the joining month' : 'Charge the joining month if joined by the ${ordinal(i)}')],
          onChanged: (v) => cutoff.value = v,
        ),
        toggle('Allow part payments', 'Families can pay part of a month; the rest stays due.', installments.value, (v) => installments.value = v),
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: c.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              AppText(draft.describe(), variant: TextVariant.label, fontWeight: FontWeight.w700),
              AppText(
                draft.hasLateFee
                    ? 'Example: a ₹1,500 fee still unpaid 40 days after the due day → ${formatRupees(150000 + exampleLate)} (₹1,500 + ${formatRupees(exampleLate)} late fee).'
                    : 'Unpaid fees show as overdue without any extra charge.',
                variant: TextVariant.caption,
                tone: TextTone.muted,
              ),
            ],
          ),
        ),
        AppButton(title: 'Save rules', onPressed: save, loading: saving.value, disabled: saving.value, fullWidth: true),
      ],
    );
  }
}
