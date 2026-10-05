/// Presentational widgets of the v4.0 AI screens (result cards, tiles, chat bubble). Kept free of app-shell
/// imports so layout tests can pump them on their own.
library;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ai_common.dart';
import 'ai_logic.dart';

BadgeTone aiScoreTone(double percent) => percent >= 75 ? BadgeTone.success : percent >= 40 ? BadgeTone.warning : BadgeTone.destructive;

/// The result: score ring, verdict, what was good / missing / mistakes / tips, model answer and actions.
class AnswerFeedbackCard extends ConsumerWidget {
  final AnswerFeedback result;
  final String? question;
  final VoidCallback? onAskTutor;
  final VoidCallback? onAgain;
  const AnswerFeedbackCard({super.key, required this.result, this.question, this.onAskTutor, this.onAgain});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final r = result;
    final tone = aiScoreTone(r.percent);
    final color = switch (tone) { BadgeTone.success => Palette.emerald[600]!, BadgeTone.warning => Palette.amber[600]!, _ => Palette.rose[600]! };
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.lg,
        children: [
          Row(
            spacing: Spacing.lg,
            children: [
              SizedBox(
                width: 76,
                height: 76,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(child: CircularProgressIndicator(value: r.percent / 100, strokeWidth: 7, color: color, backgroundColor: c.muted)),
                    FittedBox(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          AppText(fmtMarks(r.estimatedMarks), variant: TextVariant.title, color: color),
                          AppText('of ${fmtMarks(r.maxMarks)}', variant: TextVariant.small, tone: TextTone.muted),
                        ]),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    AppText('Estimated ${fmtMarks(r.estimatedMarks)} / ${fmtMarks(r.maxMarks)}', variant: TextVariant.label, color: color),
                    AppText(r.verdict, variant: TextVariant.body),
                  ],
                ),
              ),
            ],
          ),
          if (question != null && question!.isNotEmpty) AppText('Q: $question', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 4),
          if (!r.readable) AppBadge(label: 'Photo was hard to read', tone: BadgeTone.warning, icon: Icon(LucideIcons.triangleAlert, size: 12, color: Palette.amber[700])),
          AiBullets(title: 'What you did well', items: r.whatWasGood, icon: LucideIcons.circleCheck, color: Palette.emerald[600]!),
          AiBullets(title: 'Missing steps', items: r.missingSteps, icon: LucideIcons.listPlus, color: Palette.amber[700]!),
          AiBullets(title: 'Mistakes', items: r.mistakes, icon: LucideIcons.circleX, color: Palette.rose[600]!),
          AiBullets(title: 'Tips for full marks', items: r.tips, icon: LucideIcons.lightbulb, color: c.primary),
          if (r.modelAnswerOutline.trim().isNotEmpty)
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md), border: Border.all(color: c.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [const AppText('Model answer outline', variant: TextVariant.label), AppText(r.modelAnswerOutline, variant: TextVariant.body)],
              ),
            ),
          const AiDisclaimer('This is an AI estimate, not your official mark. Ask your tutor if anything looks wrong.'),
          if (onAskTutor != null || onAgain != null)
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                if (onAskTutor != null) AppButton(title: 'Ask my tutor', onPressed: onAskTutor, icon: const Icon(LucideIcons.messageCircleQuestionMark, size: 16, color: Palette.white)),
                if (onAgain != null) AppButton(title: 'Check another', variant: ButtonVariant.outline, onPressed: onAgain, icon: Icon(LucideIcons.rotateCcw, size: 16, color: c.foreground)),
              ],
            ),
        ],
      ),
    );
  }
}

/// AI suggestion: per-question marks (adjustable in half marks), total, confidence, remark and Approve.
class GradingResultCard extends ConsumerWidget {
  final GradingResult result;
  final List<GradedQuestion> questions;
  final int examTotal;
  final TextEditingController remark;
  final bool saving;
  final void Function(int index, double value) onChanged;
  final VoidCallback? onApprove;
  const GradingResultCard({super.key, required this.result, required this.questions, required this.examTotal, required this.remark, required this.onChanged, this.onApprove, this.saving = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final total = gradingTotal(questions);
    final score = toMarkScore(total, examTotal);
    final conf = switch (result.confidence) { 'high' => (BadgeTone.success, 'High confidence'), 'low' => (BadgeTone.destructive, 'Low confidence: check carefully'), _ => (BadgeTone.warning, 'Medium confidence') };
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    const AppText('Suggested marks', variant: TextVariant.heading),
                    AppBadge(label: conf.$2, tone: conf.$1),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  AppText('${fmtMarks(total)} / $examTotal', variant: TextVariant.title, color: c.primary),
                  if (score != total) AppText('saves as $score', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ],
          ),
          if (result.unreadable.isNotEmpty)
            AiBullets(title: 'Could not read', items: result.unreadable, icon: LucideIcons.triangleAlert, color: Palette.amber[700]!),
          for (var i = 0; i < questions.length; i++)
            Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md), border: Border.all(color: c.border)),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        AppText(questions[i].label, variant: TextVariant.label),
                        if (questions[i].reason.isNotEmpty) AppText(questions[i].reason, variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  ),
                  AppIconButton(
                    label: 'Half mark less for ${questions[i].label}',
                    size: 32,
                    onPressed: questions[i].awarded <= 0 ? null : () => onChanged(i, stepMark(questions[i].awarded, -0.5, questions[i].max)),
                    icon: Icon(LucideIcons.minus, size: 14, color: c.foreground),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 48),
                    child: AppText('${fmtMarks(questions[i].awarded)}/${fmtMarks(questions[i].max)}', variant: TextVariant.label, textAlign: TextAlign.center),
                  ),
                  AppIconButton(
                    label: 'Half mark more for ${questions[i].label}',
                    size: 32,
                    onPressed: questions[i].awarded >= questions[i].max ? null : () => onChanged(i, stepMark(questions[i].awarded, 0.5, questions[i].max)),
                    icon: Icon(LucideIcons.plus, size: 14, color: c.foreground),
                  ),
                ],
              ),
            ),
          AppInput(label: 'Remark for the student', controller: remark, multiline: true, minLines: 2, maxLength: 300),
          const AiDisclaimer('AI suggestions only. You decide the final marks; nothing is saved until you approve.'),
          AppButton(title: saving ? 'Saving…' : 'Approve & save $score/$examTotal', loading: saving, fullWidth: true, variant: ButtonVariant.success, onPressed: onApprove, icon: const Icon(LucideIcons.check, size: 16, color: Palette.white)),
        ],
      ),
    );
  }
}

/// Count and marks-each steppers for one question type.
class MixRowEditor extends ConsumerWidget {
  final MixRow row;
  final ValueChanged<MixRow> onChanged;
  const MixRowEditor({super.key, required this.row, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    Widget stepper(String label, String value, VoidCallback? minus, VoidCallback? plus) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIconButton(label: 'Less $label', size: 32, onPressed: minus, icon: Icon(LucideIcons.minus, size: 14, color: minus == null ? c.mutedForeground : c.foreground)),
            ConstrainedBox(constraints: const BoxConstraints(minWidth: 30), child: AppText(value, variant: TextVariant.label, textAlign: TextAlign.center)),
            AppIconButton(label: 'More $label', size: 32, onPressed: plus, icon: Icon(LucideIcons.plus, size: 14, color: plus == null ? c.mutedForeground : c.foreground)),
          ],
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 4),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md), border: Border.all(color: c.border)),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Spacing.sm,
        children: [
          ConstrainedBox(constraints: const BoxConstraints(minWidth: 96), child: AppText(paperTypeLabels[row.type] ?? row.type, variant: TextVariant.label)),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              stepper('questions', '${row.count}', row.count > 0 ? () => onChanged(row.copyWith(count: row.count - 1)) : null, row.count < 40 ? () => onChanged(row.copyWith(count: row.count + 1)) : null),
              const AppText('×', variant: TextVariant.caption, tone: TextTone.muted),
              stepper('marks', '${fmtMarks(row.marks)}m', row.marks > 0.5 ? () => onChanged(row.copyWith(marks: row.marks - (row.marks > 1 ? 1 : 0.5))) : null, row.marks < 20 ? () => onChanged(row.copyWith(marks: row.marks + (row.marks >= 1 ? 1 : 0.5))) : null),
            ],
          ),
        ],
      ),
    );
  }
}

class AskMessage {
  final String question;
  final String? answer, error, tool;
  final AskTable? table;
  final List<({String label, String route})> actions;
  final bool pending;
  const AskMessage({required this.question, this.answer, this.error, this.tool, this.table, this.actions = const [], this.pending = false});
}

/// One question and its answer: text, the report table (CSV export) and shortcut buttons.
class AskDataBubble extends HookConsumerWidget {
  final AskMessage message;
  final ValueChanged<String> onAction;
  final VoidCallback onExport;
  const AskDataBubble({super.key, required this.message, required this.onAction, required this.onExport});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final showAll = useState(false);
    final m = message;
    final t = m.table;
    final rows = t == null ? const <List<Object?>>[] : (showAll.value ? t.rows : t.rows.take(20).toList());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
              decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(Radii.lg)),
              child: AppText(m.question, variant: TextVariant.body, color: c.primaryForeground),
            ),
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              if (m.pending)
                Row(spacing: Spacing.sm, children: [
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  Expanded(child: AppText('Looking at your data…', variant: TextVariant.caption, tone: TextTone.muted)),
                ])
              else if (m.error != null)
                Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.sm, children: [
                  Icon(LucideIcons.circleAlert, size: 16, color: c.destructive),
                  Expanded(child: AppText(m.error!, variant: TextVariant.body, color: c.destructive)),
                ])
              else
                AppText(m.answer ?? '', variant: TextVariant.body),
              if (t != null && t.rows.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.md),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowHeight: 36,
                      dataRowMinHeight: 32,
                      dataRowMaxHeight: 48,
                      columnSpacing: Spacing.lg,
                      horizontalMargin: Spacing.sm,
                      headingRowColor: WidgetStatePropertyAll(c.surface),
                      columns: [for (final col in t.columns) DataColumn(label: AppText(col, variant: TextVariant.small, fontWeight: FontWeight.w700))],
                      rows: [
                        for (final r in rows)
                          DataRow(cells: [
                            for (final v in r) DataCell(ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: AppText(cellText(v), variant: TextVariant.small, maxLines: 2))),
                          ]),
                      ],
                    ),
                  ),
                ),
                if (t.rows.length > 20 && !showAll.value) AppButton(title: 'Show all ${t.rows.length} rows', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => showAll.value = true),
              ],
              if (t != null && t.rows.isEmpty && !m.pending) const AppText('No matching rows.', variant: TextVariant.caption, tone: TextTone.muted),
              if (!m.pending && (m.actions.isNotEmpty || (t?.rows.isNotEmpty ?? false)))
                Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [
                  if (t != null && t.rows.isNotEmpty) AppButton(title: 'Export CSV', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onExport, icon: Icon(LucideIcons.download, size: 14, color: c.foreground)),
                  for (final a in m.actions) AppButton(title: a.label, size: ButtonSize.sm, variant: ButtonVariant.secondary, onPressed: () => onAction(a.route), rightIcon: Icon(LucideIcons.chevronRight, size: 14, color: c.foreground)),
                ]),
            ],
          ),
        ),
      ],
    );
  }
}

/// One student: month numbers, the editable remark, draft/approved state and Approve.
class RemarkTile extends ConsumerWidget {
  final RemarkStats stats;
  final TextEditingController controller;
  final bool approved, aiDrafted, selected, busy, disabled;
  final ValueChanged<bool> onSelect;
  final VoidCallback onEdited, onApprove;
  const RemarkTile({
    super.key,
    required this.stats,
    required this.controller,
    required this.approved,
    required this.aiDrafted,
    required this.selected,
    required this.onSelect,
    required this.onEdited,
    required this.onApprove,
    this.busy = false,
    this.disabled = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = stats;
    final trend = switch (s.trend) { 'up' => ' ↑', 'down' => ' ↓', _ => '' };
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Checkbox(value: selected, onChanged: disabled ? null : (v) => onSelect(v ?? false)),
              Expanded(child: AppText(s.name, variant: TextVariant.label, maxLines: 2)),
              AppBadge(label: approved ? 'Approved' : aiDrafted ? 'AI draft' : 'Draft', tone: approved ? BadgeTone.success : aiDrafted ? BadgeTone.violet : BadgeTone.neutral),
            ],
          ),
          Wrap(spacing: 6, runSpacing: 6, children: [
            AppBadge(label: 'Attendance ${s.attendancePercent == null ? '—' : '${s.attendancePercent}%'}'),
            AppBadge(label: 'Average ${s.averagePercent == null ? '—' : '${s.averagePercent}%$trend'}', tone: s.trend == 'down' ? BadgeTone.warning : BadgeTone.neutral),
            AppBadge(label: 'Homework ${s.homeworkTotal == 0 ? '—' : '${s.homeworkDone}/${s.homeworkTotal}'}'),
          ]),
          AppInput(controller: controller, multiline: true, minLines: 2, maxLength: 600, placeholder: 'Write a remark or use Draft with AI', onChanged: (_) => onEdited(), enabled: !disabled),
          Align(
            alignment: Alignment.centerRight,
            child: AppButton(
              title: approved ? 'Approved' : 'Approve',
              size: ButtonSize.sm,
              variant: approved ? ButtonVariant.ghost : ButtonVariant.success,
              loading: busy,
              onPressed: approved || disabled ? null : onApprove,
              icon: Icon(approved ? LucideIcons.circleCheck : LucideIcons.check, size: 14, color: approved ? Palette.emerald[600] : Palette.white),
            ),
          ),
          if (approved) AppText('Prints on the report card', variant: TextVariant.small, color: c.mutedForeground),
        ],
      ),
    );
  }
}
