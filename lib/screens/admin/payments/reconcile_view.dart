/// Bank Reconciliation content (summary, tabs, match cards) and its sheets, without the route scaffold.
library;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../hooks/use_windowed.dart';
import '../../../lib/bank_statement.dart';
import '../../../lib/date_utils.dart' show formatRupees, formatDisplayDate;
import '../../../lib/fee_engine.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'fee_plans_sheets.dart' show monthOptions, currentYm;
import 'finance_math.dart' show paiseToInput, parseRupeesToPaise;
import 'payments_common.dart' show SheetForm;
import 'reconcile_data.dart';

enum RecTab { matched, review, unmatched, waiting }

/// Everything below the app bar (separate from the screen for layout tests).
class ReconcileBody extends HookConsumerWidget {
  final ReconcileData data;
  final ReconcileResult result;
  final String? busy;
  final VoidCallback onImport;
  final VoidCallback onVerifyAll;
  final void Function(CreditMatch m, {bool useBankAmount}) onVerify;
  final void Function(CreditMatch m) onCreateFromReference;
  final void Function(CreditMatch m) onNotMatch;
  final void Function(BankCredit c) onAssign;
  final void Function(BankCredit c) onIgnore;
  final void Function(Claim c) onReject;
  const ReconcileBody({
    super.key,
    required this.data,
    required this.result,
    this.busy,
    required this.onImport,
    required this.onVerifyAll,
    required this.onVerify,
    required this.onCreateFromReference,
    required this.onNotMatch,
    required this.onAssign,
    required this.onIgnore,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tab = useState(result.exact.isNotEmpty ? RecTab.matched : (result.suggested.isNotEmpty ? RecTab.review : RecTab.unmatched));
    final disabled = busy != null;
    final matched = useWindowed(result.exact);
    final review = useWindowed(result.suggested);
    final unmatched = useWindowed(result.unmatched);
    final waiting = useWindowed(result.unclaimed);
    final last = data.imports.firstOrNull;
    final showHistory = useState(false);
    final exactTotal = result.exact.fold<int>(0, (s, m) => s + (m.claim?.amountPaise ?? 0));

    Widget bankSide(BankCredit cr) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.landmark, size: 14, color: c.mutedForeground),
                Expanded(child: AppText('Bank · ${formatDisplayDate(cr.date)}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1)),
                AppText(
                  cr.allocatedPaise > 0 ? '${formatRupees(cr.remainingPaise)} left' : formatRupees(cr.amountPaise),
                  variant: TextVariant.label,
                  fontWeight: FontWeight.w800,
                ),
              ],
            ),
            AppText(cr.narration, variant: TextVariant.caption, maxLines: 2),
            if (cr.utr != null) AppText('UTR ${cr.utr}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
          ],
        );

    Widget appSide(Claim cl) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.user, size: 14, color: c.mutedForeground),
                Expanded(child: AppText(cl.names, variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 2)),
                AppText(formatRupees(cl.amountPaise), variant: TextVariant.label, fontWeight: FontWeight.w800),
              ],
            ),
            AppText([cl.periods, if (cl.utr != null) 'UTR ${cl.utr}', if (cl.date.isNotEmpty) 'paid ${formatDisplayDate(cl.date)}'].join(' · '), variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
          ],
        );

    Widget reason(String text, Color color) => Row(
          spacing: 6,
          children: [
            Icon(LucideIcons.sparkles, size: 13, color: color),
            Expanded(child: AppText(text, variant: TextVariant.caption, color: color, fontWeight: FontWeight.w600, maxLines: 2)),
          ],
        );

    Widget actions(List<Widget> buttons) => Wrap(spacing: Spacing.sm, runSpacing: Spacing.xs, alignment: WrapAlignment.end, children: buttons);

    AppButton btn(String title, VoidCallback onTap, {ButtonVariant variant = ButtonVariant.primary, Color? color}) =>
        AppButton(title: title, size: ButtonSize.sm, variant: variant, color: color, disabled: disabled, onPressed: onTap, borderRadius: BorderRadius.circular(Radii.full));

    Widget matchCard(CreditMatch m) => AppCard(
          key: ValueKey('m-${m.credit.id}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              appSide(m.claim!),
              Container(height: 1, color: c.border),
              bankSide(m.credit),
              reason(m.reason, Palette.emerald[600]!),
              actions([btn('Verify', () => onVerify(m), color: Palette.emerald[600])]),
            ],
          ),
        );

    Widget reviewCard(CreditMatch m) {
      final cl = m.claim;
      final diff = m.differencePaise;
      return AppCard(
        key: ValueKey('r-${m.credit.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            if (cl != null)
              appSide(cl)
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  AppText(data.nameOf(m.studentId!), variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 2),
                  AppText(m.months.map((mo) => ymLabel(ymOf(mo.year, mo.month))).join(', '), variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                ],
              ),
            Container(height: 1, color: c.border),
            bankSide(m.credit),
            reason(m.reason, Palette.amber[700]!),
            if (cl != null && diff != 0)
              AppText(
                diff > 0 ? 'Bank received ${formatRupees(diff)} more than submitted (overpaid).' : 'Bank received ${formatRupees(-diff)} less than submitted (short payment).',
                variant: TextVariant.caption,
                color: diff > 0 ? Palette.indigo[600] : c.destructive,
              ),
            actions([
              btn('Not a match', () => onNotMatch(m), variant: ButtonVariant.ghost),
              if (cl == null) btn('Create & verify', () => onCreateFromReference(m), color: Palette.emerald[600]),
              if (cl != null && diff != 0 && cl.payments.length == 1) btn('Verify at ${formatRupees(m.credit.remainingPaise)}', () => onVerify(m, useBankAmount: true), variant: ButtonVariant.outline),
              if (cl != null && diff <= 0) btn(diff == 0 ? 'Verify' : 'Verify as submitted', () => onVerify(m), color: Palette.emerald[600]),
              if (cl != null && diff > 0) btn('Verify ${formatRupees(cl.amountPaise)}', () => onVerify(m), color: Palette.emerald[600]),
            ]),
          ],
        ),
      );
    }

    Widget unmatchedCard(CreditMatch m) => AppCard(
          key: ValueKey('u-${m.credit.id}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              bankSide(m.credit),
              AppText(m.reason, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
              actions([
                btn('Not a fee', () => onIgnore(m.credit), variant: ButtonVariant.ghost),
                btn('Assign to student', () => onAssign(m.credit)),
              ]),
            ],
          ),
        );

    Widget waitingCard(Claim cl) => AppCard(
          key: ValueKey('w-${cl.key}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              appSide(cl),
              AppText('No matching credit in the imported statements yet. Import a newer statement, or reject if the money never came.', variant: TextVariant.caption, tone: TextTone.muted),
              actions([btn('Reject', () => onReject(cl), variant: ButtonVariant.outline)]),
            ],
          ),
        );

    Widget list<T>(Windowed<T> w, Widget Function(T) card, String emptyTitle, String emptyText) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            if (w.visible.isEmpty) EmptyState(title: emptyTitle, description: emptyText, icon: Icon(LucideIcons.circleCheck, size: 26, color: c.mutedForeground)),
            for (final x in w.visible) card(x),
            ShowMore(remaining: w.remaining, pageSize: w.pageSize, onTap: w.showMore),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  Icon(LucideIcons.fileSpreadsheet, size: 20, color: Palette.indigo[500]),
                  const Expanded(child: AppText('Bank statement', variant: TextVariant.subheading, fontWeight: FontWeight.w800)),
                ],
              ),
              const AppText(
                'Download the account statement as CSV from your bank app or net banking (SBI, HDFC, ICICI, Axis, Kotak, Canara, IOB, Indian Bank) or a PhonePe / GPay Business report, then import it here. Re-importing the same lines is safe.',
                variant: TextVariant.caption,
                tone: TextTone.muted,
              ),
              if (last != null)
                Tap(
                  onTap: data.imports.length > 1 ? () => showHistory.value = !showHistory.value : null,
                  child: Row(
                    spacing: 6,
                    children: [
                      Expanded(child: AppText('Last import: ${last.bank ?? last.fileName} · ${last.credits} credits (${last.fresh} new) · ${formatDisplayDate(last.createdAt)}', variant: TextVariant.caption, maxLines: 2)),
                      if (data.imports.length > 1) Icon(showHistory.value ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 14, color: c.mutedForeground),
                    ],
                  ),
                ),
              if (showHistory.value)
                for (final imp in data.imports.skip(1))
                  AppText('${formatDisplayDate(imp.createdAt)} · ${imp.bank ?? imp.fileName} · ${imp.credits} credits, ${imp.fresh} new, ${imp.duplicates} already imported', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
              AppButton(
                title: busy ?? 'Import statement',
                loading: busy != null,
                disabled: disabled,
                onPressed: onImport,
                icon: const Icon(LucideIcons.upload, size: 16, color: Palette.white),
                fullWidth: true,
              ),
            ],
          ),
        ),
        if (data.autoClosed > 0) AppText('${data.autoClosed} credit${data.autoClosed == 1 ? ' was' : 's were'} already verified by hand and closed automatically.', variant: TextVariant.caption, tone: TextTone.muted),
        StatGrid(children: [
          StatTile(label: 'Auto-matched', value: '${result.exact.length}', sub: formatRupees(exactTotal), color: Palette.emerald[500], icon: Icon(LucideIcons.badgeCheck, size: 18, color: Palette.emerald[500]), onTap: () => tab.value = RecTab.matched),
          StatTile(label: 'To review', value: '${result.suggested.length}', sub: 'suggested', color: Palette.amber[500], icon: Icon(LucideIcons.listChecks, size: 18, color: Palette.amber[500]), onTap: () => tab.value = RecTab.review),
          StatTile(label: 'Unmatched credits', value: '${result.unmatched.length}', sub: 'nobody claimed', color: Palette.rose[500], icon: Icon(LucideIcons.circleDashed, size: 18, color: Palette.rose[500]), onTap: () => tab.value = RecTab.unmatched),
          StatTile(label: 'Waiting for bank', value: '${result.unclaimed.length}', sub: 'submitted, no credit yet', color: Palette.slate[500], icon: Icon(LucideIcons.clock, size: 18, color: Palette.slate[500]), onTap: () => tab.value = RecTab.waiting),
        ]),
        if (result.exact.isNotEmpty)
          AppButton(
            title: 'Verify all ${result.exact.length} exact match${result.exact.length == 1 ? '' : 'es'} (${formatRupees(exactTotal)})',
            onPressed: onVerifyAll,
            disabled: disabled,
            color: Palette.emerald[600],
            icon: const Icon(LucideIcons.badgeCheck, size: 16, color: Palette.white),
            fullWidth: true,
          ),
        Segmented<RecTab>(
          value: tab.value,
          scrollable: true,
          options: [
            SegmentOption(value: RecTab.matched, label: 'Matched', count: result.exact.length),
            SegmentOption(value: RecTab.review, label: 'Review', count: result.suggested.length),
            SegmentOption(value: RecTab.unmatched, label: 'Unmatched', count: result.unmatched.length),
            SegmentOption(value: RecTab.waiting, label: 'Waiting', count: result.unclaimed.length),
          ],
          onChanged: (v) => tab.value = v,
        ),
        switch (tab.value) {
          RecTab.matched => list(matched, matchCard, 'No exact matches', 'Credits whose UTR or reference and amount match a family\'s submission show here.'),
          RecTab.review => list(review, reviewCard, 'Nothing to review', 'Close matches (amount differs, same amount and date, or our reference without a submission) show here.'),
          RecTab.unmatched => list(unmatched, unmatchedCard, 'No unmatched credits', 'Every imported credit is accounted for.'),
          RecTab.waiting => list(waiting, waitingCard, 'Nothing waiting', 'Every family submission has a bank credit.'),
        },
      ],
    );
  }
}

// --------------------------------------------------------------------------------------- assign sheet

typedef AssignPick = ({String studentId, int month, int year, int amountPaise});

/// Pick who an unclaimed credit belongs to. Part of the credit can be assigned (siblings, several months): the rest
/// stays open for the next assignment.
Future<AssignPick?> showAssignSheet(BuildContext context, {required BankCredit credit, required List<ReconcileStudent> students}) => showAppSheet<AssignPick>(
      context,
      title: 'Assign ${formatRupees(credit.remainingPaise)}',
      subtitle: '${formatDisplayDate(credit.date)} · ${credit.narration}',
      scroll: false,
      builder: (_) => _AssignSheet(credit: credit, students: students),
    );

class _AssignSheet extends HookConsumerWidget {
  final BankCredit credit;
  final List<ReconcileStudent> students;
  const _AssignSheet({required this.credit, required this.students});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Our reference in the narration names the student and month even when nobody submitted it.
    final ref0 = parseFeeReference(credit.feeRef ?? credit.narration);
    final guess = ref0 == null ? null : students.where((s) => studentFeeCode(s.id) == ref0.code).toList();
    // Otherwise suggest by name in the narration.
    final byName = guess != null && guess.length == 1 ? guess.single : ([...students]..sort((a, b) => nameScore(credit.narration, b.name) - nameScore(credit.narration, a.name))).where((s) => nameScore(credit.narration, s.name) > 0).firstOrNull;
    final studentId = useState<String?>(byName?.id);
    final ym = useState(ref0 == null ? currentYm() : ymOf(ref0.year, ref0.month));
    final amount = useState(paiseToInput(credit.remainingPaise));
    final errors = useState<Map<String, String>>(const {});
    final paise = parseRupeesToPaise(amount.value);
    final rest = paise == null ? null : credit.remainingPaise - paise;

    void submit() {
      final errs = <String, String>{};
      if (studentId.value == null) errs['student'] = 'Choose the student';
      if (paise == null || paise <= 0) errs['amount'] = 'Enter the amount for this student';
      if (paise != null && paise > credit.remainingPaise) errs['amount'] = 'Only ${formatRupees(credit.remainingPaise)} of this credit is left';
      errors.value = errs;
      if (errs.isNotEmpty) return;
      Navigator.of(context).pop<AssignPick>((studentId: studentId.value!, month: ymMonth(ym.value), year: ymYear(ym.value), amountPaise: paise!));
    }

    return SheetForm(
      footer: AppButton(title: 'Record & verify', onPressed: submit, fullWidth: true),
      children: [
        AppSelect<String>(
          label: 'Student',
          value: studentId.value,
          options: [for (final s in students) SelectOption(value: s.id, label: s.name)],
          onChanged: (v) => studentId.value = v,
          searchable: true,
          required: true,
          error: errors.value['student'],
          hint: byName != null ? 'Suggested from the bank narration' : null,
        ),
        AppSelect<int>(label: 'Fee month', value: ym.value, options: monthOptions(), onChanged: (v) => ym.value = v),
        AppInput(
          label: 'Amount for this student and month (₹)',
          value: amount.value,
          onChanged: (v) => amount.value = v,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          error: errors.value['amount'],
          hint: rest != null && rest > 0 ? '${formatRupees(rest)} stays open to assign next (sibling or another month).' : null,
        ),
      ],
    );
  }
}

// --------------------------------------------------------------------------------------- column mapping

/// The bank's header was not recognised: let the admin point at the columns. Resolves with the parsed credits.
Future<ParsedStatement?> showColumnMappingSheet(BuildContext context, {required List<List<String>> rows, required String fileName}) => showAppSheet<ParsedStatement>(
      context,
      title: 'Match the columns',
      subtitle: 'We could not recognise this statement layout. Tell us which column is which.',
      scroll: false,
      builder: (_) => _MappingSheet(rows: rows, fileName: fileName),
    );

class _MappingSheet extends HookConsumerWidget {
  final List<List<String>> rows;
  final String fileName;
  const _MappingSheet({required this.rows, required this.fileName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final headerRow = useState(0);
    final date = useState<int?>(null);
    final narration = useState<int?>(null);
    final refCol = useState<int>(-1);
    final credit = useState<int?>(null);
    final drCr = useState<int>(-1);
    final scan = rows.length < 40 ? rows.length : 40;
    final header = rows.isEmpty ? const <String>[] : rows[headerRow.value];
    String colLabel(int i) {
      final h = i < header.length ? header[i].trim() : '';
      final sample = headerRow.value + 1 < rows.length && i < rows[headerRow.value + 1].length ? rows[headerRow.value + 1][i] : '';
      final text = h.isEmpty ? 'Column ${i + 1}' : h;
      return sample.isEmpty ? text : '$text  (e.g. ${sample.length > 24 ? '${sample.substring(0, 24)}…' : sample})';
    }

    final cols = [for (var i = 0; i < header.length; i++) SelectOption(value: i, label: colLabel(i))];
    final optional = [const SelectOption(value: -1, label: 'None'), ...cols];

    void apply() {
      if (date.value == null || credit.value == null) {
        toast.error('Choose the date and the credit / amount columns');
        return;
      }
      final map = drCr.value >= 0
          ? ColumnMap(date: date.value!, narration: narration.value, ref: refCol.value < 0 ? null : refCol.value, amount: credit.value, drCr: drCr.value)
          : ColumnMap(date: date.value!, narration: narration.value, ref: refCol.value < 0 ? null : refCol.value, credit: credit.value);
      final p = extractCredits(rows, headerRow.value, map, fileName: fileName);
      if (p.credits.isEmpty) {
        toast.error('No credits with these columns', 'Check the date format and the credit column.');
        return;
      }
      Navigator.of(context).pop(p);
    }

    if (rows.isEmpty) return const EmptyState(title: 'The file is empty');
    return SheetForm(
      footer: AppButton(title: 'Read credits', onPressed: apply, fullWidth: true),
      children: [
        AppSelect<int>(
          label: 'Header row (column names)',
          value: headerRow.value,
          options: [for (var i = 0; i < scan; i++) SelectOption(value: i, label: 'Row ${i + 1}: ${rows[i].where((x) => x.isNotEmpty).take(4).join(' | ')}')],
          onChanged: (v) {
            headerRow.value = v;
            date.value = null;
            narration.value = null;
            credit.value = null;
            refCol.value = -1;
            drCr.value = -1;
          },
        ),
        AppSelect<int>(label: 'Date', value: date.value, options: cols, onChanged: (v) => date.value = v, required: true),
        AppSelect<int>(label: 'Description / narration', value: narration.value, options: cols, onChanged: (v) => narration.value = v),
        AppSelect<int>(label: 'Reference / UTR (optional)', value: refCol.value, options: optional, onChanged: (v) => refCol.value = v),
        AppSelect<int>(label: 'Credit (deposit) amount', value: credit.value, options: cols, onChanged: (v) => credit.value = v, required: true, hint: 'If one Amount column holds both, pick it and the Dr/Cr column below.'),
        AppSelect<int>(label: 'Dr / Cr column (optional)', value: drCr.value, options: optional, onChanged: (v) => drCr.value = v),
        AppText('Only credits (money received) are imported.', variant: TextVariant.caption, color: c.mutedForeground),
      ],
    );
  }
}
