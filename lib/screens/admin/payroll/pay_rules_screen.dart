import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatDisplayDate, formatRupees, getStartOfMonthIST;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/paged_select.dart' show selectAll;
import '../payments/finance_math.dart' show parseRupeesToPaise;
import 'payroll_data.dart' show payrollMigration;
import 'payroll_engine.dart';

class _RulesData {
  final List<({String id, String name})> tutors;
  final Map<String, String> batchNames;
  final Map<String, List<String>> tutorBatches;
  final List<PayRule> rules;
  const _RulesData(this.tutors, this.batchNames, this.tutorBatches, this.rules);
}

Future<_RulesData> _load() async {
  final res = await Future.wait([
    selectAll((f, t) => supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').eq('is_active', true).order('full_name').range(f, t)),
    selectAll((f, t) => supabase.from('batches').select('id, name').eq('is_active', true).order('name').range(f, t)),
    selectAll((f, t) => supabase.from('batch_tutors').select('batch_id, tutor_id').order('id').range(f, t)),
    selectAll((f, t) => supabase.from('tutor_pay_rules').select('id, tutor_id, type, rate, batch_id, effective_from, notes').order('effective_from', ascending: false).range(f, t)),
  ]);
  String name(Map<String, dynamic> p) => '${p['full_name'] ?? ''}'.trim().isNotEmpty ? '${p['full_name']}'.trim() : '${p['email'] ?? 'Tutor'}';
  final tb = <String, List<String>>{};
  for (final r in res[2]) {
    (tb['${r['tutor_id']}'] ??= []).add('${r['batch_id']}');
  }
  return _RulesData(
    [for (final p in res[0]) (id: '${p['id']}', name: name(p))],
    {for (final b in res[1]) '${b['id']}': '${b['name'] ?? 'Batch'}'},
    tb,
    [for (final r in res[3]) ?PayRule.fromJson(r)],
  );
}

String ruleSummary(PayRule r) => switch (r.type) {
      PayRuleType.perClass => '${formatRupees(r.rate)} per class',
      PayRuleType.perHour => '${formatRupees(r.rate)} per hour',
      PayRuleType.fixedMonthly => '${formatRupees(r.rate)} per month',
      PayRuleType.perStudent => '${formatRupees(r.rate)} per active student / month',
    };

/// Admin › Payroll › Pay rules: each tutor's default rule plus optional per-batch overrides, dated so a raise
/// applies from a given month without rewriting history.
class PayRulesScreen extends HookConsumerWidget {
  const PayRulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final data = useAsyncData(_load);
    final today = getStartOfMonthIST();

    Future<void> addRule(({String id, String name}) tutor) async {
      final d = data.data;
      if (d == null) return;
      final saved = await showAppSheet<bool>(
        context,
        title: 'Pay rule · ${tutor.name}',
        subtitle: 'A batch rule overrides the default for that batch only.',
        builder: (_) => _RuleForm(tutorId: tutor.id, batchNames: d.batchNames, tutorBatches: d.tutorBatches[tutor.id] ?? const []),
      );
      if (saved == true) await data.refetch();
    }

    Future<void> deleteRule(PayRule r, String tutorName) async {
      if (!await confirm(context, 'Delete "${ruleSummary(r)}" for $tutorName? Payroll already approved is not changed.', title: 'Delete pay rule', confirmLabel: 'Delete', destructive: true)) return;
      try {
        await supabase.from('tutor_pay_rules').delete().eq('id', r.id);
        toast.success('Pay rule deleted');
        await data.refetch();
      } catch (e) {
        toast.error('Could not delete the rule', errorMessage(e));
      }
    }

    Widget body;
    if (data.error != null && isMissingSchema(data.error)) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: SetupNeededState(migration: payrollMigration, feature: 'Pay rules', onRetry: data.refetch));
    } else if (data.data == null) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: data.error != null ? ErrorState(error: data.error, onRetry: data.refetch) : const SkeletonList());
    } else {
      final d = data.data!;
      body = RefreshIndicator(
        onRefresh: data.refresh,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
          itemCount: d.tutors.isEmpty ? 1 : d.tutors.length,
          itemBuilder: (context, i) {
            if (d.tutors.isEmpty) return const EmptyState(title: 'No active tutors', description: 'Add tutors first, then set how each one is paid.');
            final t = d.tutors[i];
            final rules = d.rules.where((r) => r.tutorId == t.id).toList();
            return Padding(
              padding: const EdgeInsets.only(bottom: Spacing.md),
              child: AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    Row(children: [
                      Expanded(child: AppText(t.name, variant: TextVariant.subheading, maxLines: 2)),
                      AppButton(title: 'Add rule', size: ButtonSize.sm, variant: ButtonVariant.secondary, icon: const Icon(LucideIcons.plus, size: 14), onPressed: () => addRule(t)),
                    ]),
                    if (rules.isEmpty) AppText('No pay rule: classes taken will not be paid.', variant: TextVariant.caption, tone: TextTone.warning),
                    for (final r in rules)
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Icon(r.batchId == null ? LucideIcons.user : LucideIcons.layers, size: 16, color: c.mutedForeground),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              AppText(ruleSummary(r), variant: TextVariant.label, maxLines: 2),
                              AppText(
                                '${r.batchId == null ? 'Default' : (d.batchNames[r.batchId] ?? 'Old batch')} · from ${formatDisplayDate(r.effectiveFrom)}'
                                '${r.effectiveFrom.compareTo(today) > 0 ? ' (upcoming)' : ''}',
                                variant: TextVariant.caption,
                                tone: TextTone.muted,
                                maxLines: 2,
                              ),
                            ]),
                          ),
                          AppIconButton(icon: Icon(LucideIcons.trash2, size: 16, color: c.mutedForeground), accessibilityLabel: 'Delete rule', onPressed: () => deleteRule(r, t.name)),
                        ],
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }
    return Scaffold(appBar: stackAppBar(context, ref, 'Pay rules'), body: body);
  }
}

class _RuleForm extends HookConsumerWidget {
  final String tutorId;
  final Map<String, String> batchNames;
  final List<String> tutorBatches;
  const _RuleForm({required this.tutorId, required this.batchNames, required this.tutorBatches});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final type = useState(PayRuleType.perClass);
    final rate = useTextEditingController();
    final batch = useState<String>('');
    final from = useState(getStartOfMonthIST());
    final notes = useTextEditingController();
    final error = useState<String?>(null);
    final saving = useState(false);
    final ordered = [...tutorBatches.where(batchNames.containsKey), ...batchNames.keys.where((b) => !tutorBatches.contains(b))];

    Future<void> save() async {
      final paise = parseRupeesToPaise(rate.text);
      if (paise == null) {
        error.value = 'Enter the rate in rupees';
        return;
      }
      error.value = null;
      saving.value = true;
      try {
        await supabase.from('tutor_pay_rules').insert({
          'tutor_id': tutorId,
          'type': payRuleKeys[type.value],
          'rate': paise,
          'batch_id': batch.value.isEmpty ? null : batch.value,
          'effective_from': from.value,
          if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
        });
        toast.success('Pay rule saved', 'Recalculate a draft payroll to apply it.');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error('Could not save the rule', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<PayRuleType>(
          label: 'How is this tutor paid?',
          value: type.value,
          options: [for (final t in PayRuleType.values) SelectOption(value: t, label: payRuleLabels[t]!)],
          onChanged: (v) => type.value = v,
        ),
        AppInput(
          label: switch (type.value) {
            PayRuleType.perClass => 'Rate per class (₹)',
            PayRuleType.perHour => 'Rate per hour (₹)',
            PayRuleType.fixedMonthly => 'Monthly salary (₹)',
            PayRuleType.perStudent => 'Rate per active student per month (₹)',
          },
          controller: rate,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          error: error.value,
          required: true,
        ),
        AppSelect<String>(
          label: 'Applies to',
          value: batch.value,
          searchable: ordered.length > 8,
          options: [
            const SelectOption(value: '', label: 'All batches (default)'),
            for (final b in ordered) SelectOption(value: b, label: batchNames[b]!, description: tutorBatches.contains(b) ? 'Teaches this batch' : null),
          ],
          onChanged: (v) => batch.value = v,
        ),
        DateField(label: 'Effective from', value: from.value, onChanged: (v) => from.value = v),
        AppInput(label: 'Note (optional)', controller: notes, maxLength: 300),
        AppButton(title: 'Save rule', fullWidth: true, loading: saving.value, onPressed: save),
      ],
    );
  }
}
