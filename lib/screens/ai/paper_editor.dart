/// Editable preview pieces of the AI paper generator: question tile and the edit sheet.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ai_logic.dart';

const _letters = ['A', 'B', 'C', 'D', 'E', 'F'];

/// One question with its marks, options (answer highlighted), answer and the per-question actions.
class PaperQuestionTile extends ConsumerWidget {
  final int number;
  final PaperQuestion q;
  final bool busy, first, last;
  final VoidCallback? onEdit, onRegenerate, onUp, onDown, onDelete;
  const PaperQuestionTile({super.key, required this.number, required this.q, this.busy = false, this.first = false, this.last = false, this.onEdit, this.onRegenerate, this.onUp, this.onDown, this.onDelete});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final answerColor = Palette.emerald[600]!;
    Widget act(IconData icon, String label, VoidCallback? onTap) =>
        AppIconButton(label: label, onPressed: busy ? null : onTap, size: 36, icon: Icon(icon, size: 16, color: onTap == null || busy ? c.mutedForeground.withValues(alpha: 0.4) : c.foreground));
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: c.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              AppText('$number.', variant: TextVariant.label),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    AppText(q.q, variant: TextVariant.body),
                    if (q.qTa != null) AppText(q.qTa!, variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
              AppBadge(label: '${fmtMarks(q.marks)} m', tone: BadgeTone.primary),
            ],
          ),
          if (q.options.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: Spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  for (var i = 0; i < q.options.length; i++)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Icon(i == q.answerIndex ? LucideIcons.circleCheck : LucideIcons.circle, size: 15, color: i == q.answerIndex ? answerColor : c.mutedForeground),
                        Expanded(child: AppText('${_letters[i % _letters.length]}. ${q.options[i]}', variant: TextVariant.caption, color: i == q.answerIndex ? answerColor : null)),
                      ],
                    ),
                ],
              ),
            ),
          if (q.options.isEmpty && q.answer.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(color: answerColor.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(Radii.sm)),
              child: AppText('Answer: ${q.answer}', variant: TextVariant.caption, maxLines: 6, overflow: TextOverflow.ellipsis),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 4,
            children: [
              Wrap(spacing: 6, runSpacing: 4, children: [
                AppBadge(label: q.difficulty),
                if (q.topic.isNotEmpty) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 180), child: AppBadge(label: q.topic, tone: BadgeTone.info)),
              ]),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  act(LucideIcons.arrowUp, 'Move up', first ? null : onUp),
                  act(LucideIcons.arrowDown, 'Move down', last ? null : onDown),
                  act(LucideIcons.pencil, 'Edit question', onEdit),
                  busy
                      ? const SizedBox(width: 36, height: 36, child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2)))
                      : act(LucideIcons.refreshCw, 'Regenerate question', onRegenerate),
                  act(LucideIcons.trash2, 'Delete question', onDelete),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Edit sheet: text, marks, options + correct answer (MCQ) or model answer. Pops the edited question.
Future<PaperQuestion?> showEditQuestionSheet(BuildContext context, PaperQuestion q) => showAppSheet<PaperQuestion>(
      context,
      title: 'Edit question',
      builder: (_) => _EditQuestion(q: q),
    );

class _EditQuestion extends HookConsumerWidget {
  final PaperQuestion q;
  const _EditQuestion({required this.q});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final text = useTextEditingController(text: q.q);
    final marks = useTextEditingController(text: fmtMarks(q.marks));
    final answer = useTextEditingController(text: q.answer);
    final options = [for (var i = 0; i < 4; i++) useTextEditingController(text: i < q.options.length ? q.options[i] : '')];
    final correct = useState(q.answerIndex ?? 0);
    final mcq = q.type == 'mcq';

    void save() {
      final m = double.tryParse(marks.text.trim());
      if (text.text.trim().isEmpty) return toast.error('The question cannot be empty');
      if (m == null || m <= 0 || m > 20) return toast.error('Marks must be between 0.5 and 20');
      final opts = [for (final o in options) o.text.trim()];
      if (mcq && (opts.where((o) => o.isNotEmpty).length < 2 || opts[correct.value].isEmpty)) return toast.error('Fill at least 2 options and mark a filled one correct');
      Navigator.of(context).pop(q.copyWith(
        q: text.text.trim(),
        marks: (m * 2).round() / 2,
        options: mcq ? opts : null,
        answerIndex: mcq ? correct.value : null,
        answer: mcq && answer.text.trim().isEmpty ? opts[correct.value] : answer.text.trim(),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Question', controller: text, multiline: true, minLines: 3),
        AppInput(
          label: 'Marks',
          controller: marks,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        ),
        if (mcq) ...[
          const FieldLabel('Options (tap the circle for the correct one)'),
          for (var i = 0; i < 4; i++)
            Row(
              spacing: Spacing.sm,
              children: [
                AppIconButton(
                  label: 'Mark option ${_letters[i]} correct',
                  size: 40,
                  onPressed: () => correct.value = i,
                  icon: Icon(correct.value == i ? LucideIcons.circleCheck : LucideIcons.circle, size: 20, color: correct.value == i ? Palette.emerald[600] : null),
                ),
                Expanded(child: AppInput(controller: options[i], placeholder: 'Option ${_letters[i]}')),
              ],
            ),
        ],
        AppInput(label: mcq ? 'Explanation (optional)' : 'Model answer', controller: answer, multiline: true, minLines: 2),
        Row(
          spacing: Spacing.md,
          children: [
            Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop())),
            Expanded(child: AppButton(title: 'Save', onPressed: save)),
          ],
        ),
      ],
    );
  }
}
