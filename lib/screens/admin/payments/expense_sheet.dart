import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_layout.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show getTodayIST;
import '../../../lib/haptics.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'finance_math.dart';
import 'payments_common.dart';

/// `other_income.category` values (20260929_finance.sql CHECK constraint).
const incomeCategories = ['admission_fee', 'material_sale', 'exam_fee', 'donation', 'other'];

/// `expenses.payment_method` / `other_income.payment_method` values.
const entryMethods = ['cash', 'upi', 'bank', 'card', 'other'];

const _titleHints = {
  'salary': 'e.g. Ms. Priya – September salary',
  'rent': 'e.g. Hall rent – October',
  'electricity': 'e.g. EB bill – Sep/Oct',
  'internet': 'e.g. Airtel fibre – monthly',
  'stationery': 'e.g. Markers, chart paper',
  'printing': 'e.g. Test papers – 120 copies',
  'marketing': 'e.g. Pamphlets for admissions',
  'maintenance': 'e.g. Fan repair',
  'admission_fee': 'e.g. Admission – Arjun (Std 9)',
  'material_sale': 'e.g. Study material – 12 sets',
  'exam_fee': 'e.g. Model exam fee – Std 10',
};

/// Add / edit one expense (`kind: 'expense'`) or other-income entry (`kind: 'income'`). Resolves `true` when saved
/// or deleted. Admin only (RLS); a missing finance migration shows a clear message instead of failing silently.
Future<bool?> showFinanceEntrySheet(BuildContext context, {required String kind, FinanceEntry? editing}) => showAppSheet<bool>(
  context,
  title: '${editing != null ? 'Edit' : 'Add'} ${kind == 'expense' ? 'expense' : 'income'}',
  subtitle: kind == 'expense' ? 'Money paid out: salary, rent, bills, supplies' : 'Money received other than monthly fees',
  scroll: false,
  builder: (_) => _EntrySheet(kind: kind, editing: editing),
);

class _EntrySheet extends HookConsumerWidget {
  final String kind;
  final FinanceEntry? editing;
  const _EntrySheet({required this.kind, required this.editing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final e = editing;
    final isExpense = kind == 'expense';
    final cats = isExpense ? expenseCategories : incomeCategories;
    final today = getTodayIST();

    final category = useState(e?.category ?? (isExpense ? 'salary' : 'admission_fee'));
    final title = useTextEditingController(text: e?.title ?? '');
    final amount = useTextEditingController(text: e != null ? paiseToInput(e.amount) : '');
    final date = useState(e?.date ?? today);
    final method = useState(e != null && entryMethods.contains(e.method) ? e.method : 'cash');
    final paidTo = useTextEditingController(text: e?.paidTo ?? '');
    final reference = useTextEditingController(text: e?.referenceNo ?? '');
    final notes = useTextEditingController(text: e?.notes ?? '');
    final errors = useState<Map<String, String>>(const {});
    final busy = useState<String?>(null); // 'save' | 'delete'
    final table = isExpense ? 'expenses' : 'other_income';

    String failure(Object err) => isMissingSchema(err) ? 'Finance is not set up yet — apply the finance migration (20260929_finance.sql).' : errorMessage(err);

    Future<void> save() async {
      if (busy.value != null) return;
      final errs = <String, String>{};
      final t = title.text.trim();
      final paise = parseRupeesToPaise(amount.text);
      if (t.isEmpty) errs['title'] = 'Add a short description';
      if (t.length > 120) errs['title'] = 'Keep it under 120 characters';
      if (paise == null || paise <= 0 || paise > maxEntryPaise) errs['amount'] = 'Enter an amount like 2500 or 2500.50';
      if (date.value.isEmpty || date.value.compareTo(today) > 0) errs['date'] = 'Pick a date up to today';
      if (paidTo.text.trim().length > 120) errs['paidTo'] = 'Keep it under 120 characters';
      if (reference.text.trim().length > 80) errs['reference'] = 'Keep it under 80 characters';
      errors.value = errs;
      if (errs.isNotEmpty) return;
      final row = <String, dynamic>{
        'category': category.value,
        'title': t,
        'amount': paise,
        isExpense ? 'expense_date' : 'income_date': date.value,
        'payment_method': method.value,
        'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
        if (isExpense) 'paid_to': paidTo.text.trim().isEmpty ? null : paidTo.text.trim(),
        if (isExpense) 'reference_no': reference.text.trim().isEmpty ? null : reference.text.trim(),
      };
      busy.value = 'save';
      try {
        if (e != null) {
          await supabase.from(table).update(row).eq('id', e.id);
        } else {
          await supabase.from(table).insert(row);
        }
        haptics.successPattern();
        toast.success(e != null ? 'Entry updated' : (isExpense ? 'Expense added' : 'Income added'), '${categoryLabel(category.value)} · ${rupees(paise!)}');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error('Could not save', failure(err));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> delete() async {
      if (e == null || busy.value != null) return;
      if (!await confirm(
        context,
        'Delete "${e.title}" (${rupees(e.amount)}, ${e.date})? This cannot be undone.',
        title: 'Delete entry',
        confirmLabel: 'Delete',
        destructive: true,
      )) {
        return;
      }
      busy.value = 'delete';
      try {
        await supabase.from(table).delete().eq('id', e.id);
        toast.success('Entry deleted');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error('Could not delete', failure(err));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    void clear(String k) {
      if (errors.value.containsKey(k)) errors.value = {...errors.value}..remove(k);
    }

    final stack = useLayout().isSmall || MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final actions = <Widget>[
      if (e != null)
        AppButton(
          title: 'Delete',
          variant: ButtonVariant.destructive,
          onPressed: busy.value != null ? null : delete,
          loading: busy.value == 'delete',
          icon: const Icon(LucideIcons.trash2, size: 15, color: Palette.white),
        ),
      AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: busy.value != null ? null : () => Navigator.of(context).pop()),
      AppButton(title: e != null ? 'Save changes' : 'Save', onPressed: busy.value != null ? null : save, loading: busy.value == 'save'),
    ];

    return SheetForm(
      busy: busy.value != null,
      footer: stack
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: actions)
          : Row(
              spacing: Spacing.sm,
              children: [for (var i = 0; i < actions.length; i++) e != null && i == 0 ? actions[i] : Expanded(child: actions[i])],
            ),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.xs,
          children: [
            const FieldLabel('Category', required: true),
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                for (final cat in cats)
                  AppChip(
                    label: categoryLabel(cat),
                    selected: category.value == cat,
                    color: isExpense ? Palette.rose[600] : Palette.emerald[600],
                    onTap: () {
                      haptics.selection();
                      category.value = cat;
                    },
                  ),
              ],
            ),
          ],
        ),
        AppInput(
          label: 'Description',
          required: true,
          placeholder: _titleHints[category.value] ?? 'What was it for?',
          controller: title,
          maxLength: 120,
          error: errors.value['title'],
          onChanged: (_) => clear('title'),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppInput(
                label: 'Amount (₹)',
                required: true,
                placeholder: '0',
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                error: errors.value['amount'],
                onChanged: (_) => clear('amount'),
              ),
            ),
            Expanded(
              child: DateField(
                label: isExpense ? 'Paid on' : 'Received on',
                value: date.value,
                maximumDate: DateTime.parse(today),
                error: errors.value['date'],
                onChanged: (v) {
                  date.value = v;
                  clear('date');
                },
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.xs,
          children: [
            const FieldLabel('Paid via'),
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                for (final m in entryMethods)
                  PresetChip(
                    label: methodLabel(m),
                    selected: method.value == m,
                    onTap: () => method.value = m,
                    surface: c.surface,
                    border: c.border,
                    foreground: c.foreground,
                  ),
              ],
            ),
          ],
        ),
        if (isExpense) ...[
          AppInput(
            label: 'Paid to (optional)',
            placeholder: category.value == 'salary' ? 'Tutor name' : 'Shop / person',
            controller: paidTo,
            maxLength: 120,
            error: errors.value['paidTo'],
          ),
          AppInput(label: 'Bill / UTR no. (optional)', placeholder: 'For your records', controller: reference, maxLength: 80, error: errors.value['reference']),
        ],
        AppInput(label: 'Notes (optional)', controller: notes, multiline: true, maxLength: 1000),
      ],
    );
  }
}
